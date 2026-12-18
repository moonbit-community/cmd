///|
fn zip_file(path : String) -> String {
  if path != "-" && !path.split("/").last().unwrap().contains(".") {
    path + ".zip"
  } else {
    path
  }
}

///|
fn edit_mode(parsed : @args.ParsedArgs) -> String? raise {
  let mut mode = None
  for key in parsed.order {
    match key {
      "delete"
      | "copy-entries"
      | "freshen"
      | "update"
      | "grow"
      | "difference-archive" => {
        if mode is Some(old) && old != key {
          raise @archivefs.ArchiveError("conflicting archive operations")
        }
        mode = Some(key)
      }
      "encrypt"
      | "password"
      | "split"
      | "fix"
      | "move"
      | "latest-time"
      | "symlinks"
      | "fifo"
      | "regex"
      | "force-zip64"
      | "filesync"
      | "temp-path" =>
        raise @archivefs.ArchiveError("unsupported archive option: " + key)
      _ => ()
    }
  }
  if parsed.last_value("split-size") is Some(value) && value != "0" {
    raise @archivefs.ArchiveError("split archives are unavailable")
  }
  if parsed.last_value("unicode") is Some(value) &&
    !(value.to_lower() is ("utf8" | "utf-8" | "u" | "y")) {
    raise @archivefs.ArchiveError("only UTF-8 member names are available")
  }
  if mode is Some("copy-entries" | "difference-archive") &&
    !parsed.contains("output-file") {
    raise @archivefs.ArchiveError("a separate output archive is required")
  }
  mode
}

///|
async fn save_archive(
  name : String,
  output : String,
  packed : Bytes,
  replace~ : Bool,
) -> Unit {
  if replace && name == output {
    @archivefs.replace_regular(name, packed)
  } else {
    @archivefs.write_archive(output, packed)
  }
}

///|
async fn select_archive(
  old : @zip.Archive,
  paths : ArrayView[String],
  parsed : @args.ParsedArgs,
  deleting~ : Bool,
  quiet~ : Bool,
) -> Bytes {
  fn patterns(names : ArrayView[String]) -> @zip_glob.Patterns {
    @zip_glob.Patterns::new(
      names,
      insensitive=false,
      literal=parsed.contains("no-wild"),
      stop_dirs=parsed.contains("wild-stop-dirs"),
    )
  }
  let names = patterns(paths)
  let includes = patterns(parsed.values("include"))
  let excludes = patterns(parsed.values("exclude"))
  guard !deleting || !paths.is_empty() || parsed.contains("include") else {
    raise @archivefs.ArchiveError("missing members to delete")
  }
  let remove = []
  let mut matched = false
  for entry in old.entries() {
    let bytes = @utf8.encode(entry.name())
    let selected = (paths.is_empty() || names.matches(bytes)) &&
      (!parsed.contains("include") || includes.matches(bytes)) &&
      !excludes.matches(bytes)
    if selected {
      matched = true
      if !quiet {
        message(
          parsed.last_value("output-file").unwrap_or(""),
          (if deleting { "deleting: " } else { " copying: " }) +
          entry.name() +
          "\n",
        )
      }
    }
    if selected == deleting {
      remove.push(entry.name())
    }
  }
  guard matched else { raise ZipFailure(12, "\nzip error: Nothing to do!\n") }
  for name in remove {
    ignore(old.remove(name))
  }
  @zip.write(old, preserve=true, max_output_bytes=@archivefs.MAX_BYTES)
}

///|
async fn changed_entries(
  old : @zip.Archive,
  items : ArrayView[@inputs.Entry],
  mode : String,
) -> Array[@inputs.Entry] {
  let dates : Map[String, (Int32, Int32)] = Map([])
  for entry in old.entries() {
    guard !dates.contains(entry.name()) else {
      raise @archivefs.ArchiveError("duplicate archive member: " + entry.name())
    }
    dates[entry.name()] = (entry.dos_date(), entry.dos_time())
  }
  let zone = @time_zone.load(fallback_utc=true)
  let changed = []
  for item in items {
    match dates.get(item.name) {
      None if mode == "freshen" => continue
      None => ()
      Some((date, time)) => {
        if mode != "grow" {
          let (day, clock) = @inputs.dos_timestamp(
            zone,
            @fs.mtime(item.source).sec(),
          )
          if mode == "difference-archive" {
            if date == day &&
              clock == time &&
              old.get(item.name) is Some(data) &&
              data.length().to_uint64() == item.size() {
              continue
            }
          } else if date > day || (date == day && time >= clock) {
            continue
          }
        }
        ignore(old.remove(item.name))
      }
    }
    changed.push(item)
  }
  changed
}

///|
fn dot_interval(parsed : @args.ParsedArgs) -> Int32 raise {
  guard parsed.last_value("dot-size") is Some(value) else {
    return if parsed.contains("display-dots") ||
      parsed.contains("display-globaldots") {
      10 * 1024 * 1024
    } else {
      0
    }
  }
  let text = value.to_lower()
  let (number, unit) = match text.get_char(text.length() - 1) {
    Some('k') => (text[:text.length() - 1], 1024)
    Some('m') => (text[:text.length() - 1], 1048576)
    Some('b') => (text[:text.length() - 1], 1)
    _ => (text[:], 1048576)
  }
  let n = @string.parse_int(number) catch { _ => 0 }
  guard n > 0 && n <= 2147483647 / unit else {
    raise @archivefs.ArchiveError("invalid dot size: " + value)
  }
  n * unit
}

///|
async fn report_entries(
  parsed : @args.ParsedArgs,
  name : String,
  output : String,
  written : ArrayView[@encoding.StoredEntry],
  dots : Int32,
) -> Unit {
  let log = StringBuilder()
  let mut bytes = 0
  for item in written {
    if dots > 0 {
      bytes += item.size
      if bytes >= dots {
        message(output, ".".repeat(bytes / dots))
      }
      bytes = if parsed.contains("display-globaldots") {
        bytes % dots
      } else {
        0
      }
    }
    if parsed.contains("logfile-path") {
      log.write_string("  adding: " + item.name)
      if parsed.contains("log-info") {
        log.write_string(" (\{item.size} bytes)")
      }
      log.write_char('\n')
    }
  }
  if parsed.last_value("logfile-path") is Some(path) {
    let append = parsed.contains("log-append")
    if append && @fsops.output_identity(path) is Some(log) {
      guard @fs.kind(path, follow_symlink=false) is Regular else {
        raise @archivefs.ArchiveError("log must be a regular file")
      }
      for archive in [name, output] {
        if archive != "-" && @fsops.output_identity(archive) == Some(log) {
          raise @archivefs.ArchiveError("log is also the archive")
        }
      }
    }
    @fs.write_text(
      path,
      log.to_string(),
      append~,
      create_mode=if append { OpenOrCreate } else { CreateNew },
    )
  }
}
