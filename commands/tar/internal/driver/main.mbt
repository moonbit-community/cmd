///|
async fn tar(args : ArrayView[String]) -> Unit {
  let normalized = args.to_owned()
  if normalized.get(0) is Some(first) &&
    !first.has_prefix("-") &&
    !first.is_empty() {
    normalized[0] = "-" + first
  }
  let parsed = @cli.parse(normalized, option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("tar \{MODULE_VERSION}\n")
    return
  }
  guard parsed.last_value("file") is Some(path) else {
    raise @archivefs.ArchiveError("missing -f ARCHIVE")
  }
  let modes = ["create", "list", "extract"].filter(name => parsed.contains(name))
  guard modes is [mode] else {
    raise @archivefs.ArchiveError("choose one of -c, -t or -x")
  }
  if parsed.contains("to-stdout") && mode != "extract" {
    raise @archivefs.ArchiveError("-O requires -x")
  }
  if parsed.contains("directory") && mode != "extract" {
    raise @archivefs.ArchiveError("-C requires -x")
  }
  let verbosity = parsed.occurrences.get("verbose").unwrap_or([]).length()
  let detailed = verbosity >= (if mode == "list" { 1 } else { 2 })
  let zone = if detailed {
    Some(@time_zone.load(utc=parsed.contains("utc")))
  } else {
    None
  }
  let recursive = parsed.last_occurrence(["recursion", "no-recursion"]) !=
    Some("no-recursion")
  let numeric_owner = parsed.contains("numeric-owner")
  let full_time = parsed.contains("full-time")
  if parsed.contains("skip-old-files") && parsed.contains("keep-old-files") {
    raise @archivefs.ArchiveError(
      "--skip-old-files and --keep-old-files cannot be used together",
    )
  }
  if mode == "create" {
    guard !parsed.operands.is_empty() else {
      raise @archivefs.ArchiveError("no files specified")
    }
    let collected = @archivefs.collect(parsed.operands, recursive~)
    let bytes = @ustar.write(collected)
    let archive = if parsed.contains("gzip") {
      @gzip.compress(bytes)
    } else {
      bytes
    }
    guard archive.length() <= @archivefs.MAX_BYTES else {
      raise @archivefs.ArchiveError("archive size limit exceeded")
    }
    @archivefs.write_archive(path, archive)
    if verbosity > 0 {
      let writer = if path == "-" { @stdio.stderr } else { @stdio.stdout }
      if zone is Some(zone) {
        for entry in @ustar.read(bytes) {
          writer.text.write(
            entry.describe(zone, numeric_owner~, full_time~) + "\n",
          )
        }
      } else {
        for entry in collected {
          writer.text.write(entry.name + "\n")
        }
      }
    }
    return
  }
  let input = @archivefs.read_archive(path)
  let bytes = if parsed.contains("gzip") || input.has_prefix(b"\x1f\x8b") {
    @gzip.decompress(input, max_output_bytes=@archivefs.MAX_BYTES)
  } else {
    input
  }
  let entries = @ustar.read(bytes)
  let wanted = parsed.operands
  let seen : Set[String] = Set([])
  let selected = entries.filter(entry => {
    if wanted.is_empty() {
      return true
    }
    let mut match_entry = false
    for name in wanted {
      if entry.name == name ||
        (
          recursive &&
          entry.name.has_prefix(name.trim_end(chars="/").to_owned() + "/")
        ) ||
        entry.name == name + "/" {
        seen.insert(name)
        match_entry = true
      }
    }
    match_entry
  })
  for name in wanted {
    guard seen.contains(name) else {
      raise @archivefs.ArchiveError("member not found: " + name)
    }
  }
  if mode == "list" || verbosity > 0 {
    let writer = if mode == "extract" && parsed.contains("to-stdout") {
      @stdio.stderr
    } else {
      @stdio.stdout
    }
    for entry in selected {
      let line = match zone {
        Some(zone) => entry.describe(zone, numeric_owner~, full_time~)
        None => entry.name
      }
      writer.text.write(line + "\n")
    }
  }
  if mode == "list" {
    return
  }
  if parsed.contains("to-stdout") {
    for entry in selected {
      match entry.content {
        Regular(payload) => @stdio.stdout.write(payload)
        Directory => ()
        Special =>
          raise @archivefs.ArchiveError(
            "unsupported archive member: " + entry.name,
          )
      }
    }
  } else {
    @archivefs.extract(
      selected.map(entry => @archivefs.Member::{
        name: entry.name,
        content: entry.content,
      }),
      parsed.last_value("directory").unwrap_or("."),
      create_root=false,
      skip_existing=parsed.contains("skip-old-files"),
    )
  }
}

///|
pub async fn run_main() -> Unit {
  let err = try tar(@env.args()[1:]) catch {
    @archivefs.ArchiveError(msg) => msg
    @cli.CliError(option~, message~, ..) => message + ": " + option
    error => error.to_string()
  } noraise {
    _ => return
  }
  @stdio.stderr.text.write("tar: " + err + "\n")
  @env.exit(2)
}
