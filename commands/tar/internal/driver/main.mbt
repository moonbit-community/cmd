///|
fn parse_args(args : ArrayView[String]) -> @cli.ParsedArgs raise {
  let specs = option_specs()
  guard args is [first, ..] && !first.is_empty() && !first.has_prefix("-") else {
    return @cli.parse(args, specs)
  }
  let expanded : Array[String] = []
  let mut next = 1
  for letter in first {
    expanded.push("-" + letter.to_string())
    if specs.any(spec => spec.short == Some(letter) && spec.takes_value) {
      guard args.get(next) is Some(arg) else {
        raise TarUsage(
          "Old option '" + letter.to_string() + "' requires an argument.",
        )
      }
      expanded.push(arg)
      next += 1
    }
  }
  expanded.append(args[next:])
  @cli.parse(expanded, specs)
}

///|
async fn tar(args : ArrayView[String]) -> Unit {
  let parsed = parse_args(args)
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
  let (record_size, strip) = record_options(parsed)
  let index = match parsed.last_value("index-file") {
    Some(path) =>
      Some(
        @fs.open(
          path,
          mode=WriteOnly,
          create_mode=CreateOrTruncate,
          permission=0o666,
        ),
      ) catch {
        @os_error.OsError(kind, ..) as error => {
          let reason = match kind {
            NotFound => "No such file or directory"
            NotDirectory => "Not a directory"
            AccessDenied => "Permission denied"
            _ => error.to_string()
          }
          raise @archivefs.ArchiveError(
            path +
            ": Cannot open: " +
            reason +
            "\ntar: Error is not recoverable: exiting now",
          )
        }
        error => raise error
      }
    None => None
  }
  defer (if index is Some(file) { file.close() })
  let listing : &@io.BinaryWriter = match index {
    Some(file) => (file : &@io.BinaryWriter)
    None if (mode == "create" && path == "-") ||
      (mode == "extract" && parsed.contains("to-stdout")) =>
      (@stdio.stderr : &@io.BinaryWriter)
    None => (@stdio.stdout : &@io.BinaryWriter)
  }
  if mode == "create" {
    guard !parsed.operands.is_empty() else {
      raise @archivefs.ArchiveError("no files specified")
    }
    let collected = @archivefs.collect(parsed.operands, recursive~)
    let bytes = @ustar.write(collected, record_size~)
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
      if zone is Some(zone) {
        for entry in @ustar.read(bytes) {
          listing.write(
            @utf8.encode(
              entry.describe(zone, numeric_owner~, full_time~) + "\n",
            ),
          )
        }
      } else {
        for entry in collected {
          listing.write(@utf8.encode(entry.name + "\n"))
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
  let entries = @ustar.read(bytes, ignore_zeros=parsed.contains("ignore-zeros"))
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
  let show_transformed = parsed.contains("show-transformed-names")
  let extraction : Array[@archivefs.Member] = []
  for entry in selected {
    let stripped = entry.strip_name(strip)
    if mode == "extract" && stripped.is_empty() {
      continue
    }
    if mode == "list" || verbosity > 0 {
      let display = if !show_transformed {
        entry.name
      } else if stripped.is_empty() && entry.name.has_suffix("/") {
        "/"
      } else {
        stripped
      }
      let line = match zone {
        Some(zone) =>
          entry.describe(zone, numeric_owner~, full_time~, display_name=display)
        None => display
      }
      listing.write(@utf8.encode(line + "\n"))
    }
    if mode == "extract" {
      if parsed.contains("to-stdout") {
        match entry.content {
          Regular(payload) => @stdio.stdout.write(payload)
          Directory => ()
          Special =>
            raise @archivefs.ArchiveError(
              "unsupported archive member: " + entry.name,
            )
        }
      } else {
        extraction.push({ name: stripped, content: entry.content, })
      }
    }
  }
  if mode == "extract" && !parsed.contains("to-stdout") {
    @archivefs.extract(
      extraction,
      parsed.last_value("directory").unwrap_or("."),
      create_root=false,
      skip_existing=parsed.contains("skip-old-files"),
    )
  }
  let mut missing = false
  for name in wanted {
    if !seen.contains(name) {
      @stdio.stderr.text.write("tar: " + name + ": Not found in archive\n")
      missing = true
    }
  }
  if missing {
    raise @archivefs.ArchiveError(
      "Exiting with failure status due to previous errors",
    )
  }
}

///|
pub async fn run_main() -> Unit {
  let err = try tar(@env.args()[1:]) catch {
    TarUsage(msg) =>
      msg + "\nTry 'tar --help' or 'tar --usage' for more information."
    @archivefs.ArchiveError(msg) => msg
    @cli.CliError(option~, message~, ..) => message + ": " + option
    error => error.to_string()
  } noraise {
    _ => return
  }
  @stdio.stderr.text.write("tar: " + err + "\n")
  @env.exit(2)
}
