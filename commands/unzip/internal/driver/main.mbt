///|
priv enum Action {
  Info(@listing.ZipInfo)
  Comment
  List
  Pipe
  Test
  Extract
}

///|
// In ZipInfo mode -t sends warnings to stdout just as it does for testing.
async fn Action::warning(self : Action, message : String) -> Unit {
  if self is Test || (self is Info(info) && info.totals) {
    @stdio.stdout.text.write(message)
  } else {
    @stdio.stderr.text.write(message)
  }
}

///|
async fn report_unmatched(
  includes : @zip_glob.Patterns,
  excludes : @zip_glob.Patterns,
  action : Action,
) -> Array[String] {
  let missing = includes.unmatched()
  for
    (prefix, names) in [
      ("filename", missing),
      ("excluded filename", excludes.unmatched()),
    ] {
    for name in names {
      action.warning("caution: " + prefix + " not matched:  " + name + "\n")
    }
  }
  missing
}

///|
async fn progress(
  entry : @zip.DirectoryEntry,
  path : String,
  marked_text : Bool?,
) -> Unit {
  let verb = if entry.method_id() == 0 {
    " extracting: "
  } else {
    "  inflating: "
  }
  let path = @listing.display_name(path)
  let pad = " ".repeat((22 - @utf8.encode(path).length()).max(0) + 2)
  let label = match marked_text {
    None => ""
    Some(_) if entry.uncompressed_size() == 0UL => "[empty] "
    Some(true) => "[text]  "
    Some(false) => "[binary]"
  }
  @stdio.stdout.text.write(verb + path + pad + label + "\n")
}

///|
async fn unzip(args : ArrayView[String]) -> Int32 {
  let invocation = parse_args(args)
  let parsed = invocation.options
  if parsed.contains("help") ||
    (invocation.archive is None && invocation.info is Some(_)) {
    @stdio.stdout.text.write(metadata_help())
    if parsed.order.filter(name => name == "help").length() > 1 {
      @stdio.stdout.text.write(
        "\nZipInfo uses -Z as the first option. Combine -Z2 with h, t or z to add\nheaders, totals or the archive comment. -Z1 always prints names alone.\nUse -ZlT for packed sizes and sortable times. Place -x after the archive.\n\n-L and -LL convert names before selection. -a normalizes CRLF and CR to LF\nand drops control-Z in marked text. -aa forces conversion and -b resets it.\nUse -p for a data stream without the headings or extra newlines of -c.\n",
      )
    }
    return 0
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("unzip \{MODULE_VERSION}\n")
    return 0
  }
  guard invocation.archive is Some(archive) else {
    if parsed.contains("verbose") {
      @stdio.stdout.text.write("unzip " + MODULE_VERSION + "\n")
      return 0
    }
    raise @archivefs.ArchiveError("missing archive")
  }
  let action : Action = if invocation.info is Some(info) {
    Info(info)
  } else if parsed.contains("comment") {
    Comment
  } else if parsed.contains("pipe") || parsed.contains("console") {
    if parsed.contains("test") {
      raise @archivefs.ArchiveError("choose one of -c, -p or -t")
    }
    Pipe
  } else if parsed.contains("test") {
    Test
  } else if parsed.contains("list") || parsed.contains("verbose") {
    List
  } else {
    Extract
  }
  if invocation.directory is Some(_) && !(action is Extract) {
    action.warning("caution:  not extracting; -d ignored\n")
  }
  let file = if archive == "-" {
    None
  } else {
    Some(@fs.open(archive, mode=ReadOnly))
  }
  defer (if file is Some(handle) { handle.close() })
  let source : Source = match file {
    Some(handle) if handle.kind() is Regular => RegularFile(handle)
    Some(handle) =>
      Memory(@archivefs.read_bounded(handle, @archivefs.MAX_BYTES))
    None => Memory(@archivefs.read_bounded(@stdio.stdin, @archivefs.MAX_BYTES))
  }
  let directory = source.directory()
  let quiet = parsed.order.filter(name => name == "quiet").length()
  let console = action is Pipe && !parsed.contains("pipe") && quiet == 0
  if (action is (Test | Extract | Comment | List) && quiet == 0) || console {
    @stdio.stdout.text.write("Archive:  " + archive + "\n")
    @listing.print_comment(directory.comment())
  } else if action is Comment {
    @listing.print_comment(directory.comment())
  }
  if action is Comment {
    return 0
  }
  if directory.entries().is_empty() && !(action is Info(_)) {
    action.warning("warning [" + archive + "]:  zipfile is empty\n")
    return 1
  }
  let insensitive = match action {
    Info(info) => info.insensitive
    _ => parsed.contains("ignore-case")
  }
  let includes = @zip_glob.Patterns::new(invocation.includes, insensitive~)
  let excludes = @zip_glob.Patterns::new(invocation.excludes, insensitive~)
  let selected : Array[Int32] = []
  let entries = directory.entries()
  let mut remaining = @archivefs.MAX_BYTES.to_uint64()
  for index, entry in entries {
    if !invocation.includes.is_empty() || !invocation.excludes.is_empty() {
      let bytes = @utf8.encode(invocation.names.name(entry))
      if !invocation.includes.is_empty() && !includes.credit(bytes) {
        continue
      }
      if !invocation.excludes.is_empty() && excludes.credit(bytes) {
        continue
      }
    }
    if !(action is (Info(_) | List)) {
      let size = entry.uncompressed_size()
      guard size <= remaining else {
        raise @archivefs.ArchiveError("uncompressed size limit exceeded")
      }
      remaining -= size
    }
    selected.push(index)
  }
  if action is Info(info) {
    info.print(archive, directory, selected, source.size().to_int(), (offset, n) => {
      source.read_at(offset, n)
    })
    if entries.is_empty() {
      return 1
    }
    ignore(report_unmatched(includes, excludes, action))
    return if selected.is_empty() { 11 } else { 0 }
  }
  if action is List {
    @listing.table(
      directory,
      selected,
      source.size().to_int(),
      (offset, n) => source.read_at(offset, n),
      names=invocation.names,
      verbose=parsed.contains("verbose") ||
        parsed.order.filter(name => name == "list").length() > 1,
      quiet~,
    )
    return if selected.is_empty() { 11 } else { 0 }
  }
  let members : Array[@archivefs.Member] = []
  let scratch = FixedArray::make(65536, b'\x00')
  let freshen = parsed.contains("freshen")
  let check_time = action is Extract && (freshen || parsed.contains("update"))
  let replace = check_time ||
    parsed.contains("overwrite") ||
    parsed.contains("backup")
  let details = if check_time ||
    (invocation.conversion is Auto && action is (Pipe | Extract)) {
    @listing.directory_details(source.size().to_int(), directory, (offset, n) => {
      source.read_at(offset, n)
    })
  } else {
    []
  }
  for index in selected {
    let entry = entries[index]
    let name = invocation.names.name(entry)
    let marked_text = if invocation.conversion is Auto {
      details.get(index).map(detail => detail.text)
    } else {
      None
    }
    let text = invocation.conversion is Text || marked_text == Some(true)
    match action {
      Comment | List | Info(_) => ()
      Pipe => {
        if special_entry(entry) {
          raise @archivefs.ArchiveError("unsupported archive member: " + name)
        }
        if console {
          progress(entry, name, marked_text)
        }
        source.read_entry(
          directory,
          index,
          scratch,
          bytes => @stdio.stdout.write(bytes),
          text~,
        )
        if console {
          @stdio.stdout.text.write("\n")
        }
      }
      Test => {
        source.read_entry(directory, index, scratch, _ => ())
        if quiet == 0 {
          let name = @listing.display_name(name)
          let padding = " ".repeat((22 - @utf8.encode(name).length()).max(0))
          @stdio.stdout.text.write("    testing: " + name + padding + "   OK\n")
        }
      }
      Extract => {
        let data = @buffer.Buffer()
        source.read_entry(
          directory,
          index,
          scratch,
          bytes => data.write_bytesview(bytes),
          text~,
        )
        let content : @archivefs.Content = if special_entry(entry) {
          Special
        } else if entry.is_directory() {
          Directory
        } else {
          Regular(data.to_bytes())
        }
        members.push({ name, content, })
      }
    }
  }
  if action is Extract {
    let times : Array[Int64] = []
    if check_time {
      let zone = @time_zone.load(fallback_utc=true)
      for index in selected {
        let entry = entries[index]
        if entry.is_directory() {
          times.push(0L)
          continue
        }
        let seconds = match details[index].modified {
          Some(t) => t
          None => {
            let day = entry.dos_date()
            let time = entry.dos_time()
            let clock = @time.PlainDateTime::of(
              1980 + (day >> 9),
              (day >> 5) & 15,
              day & 31,
              hour=time >> 11,
              minute=(time >> 5) & 63,
              second=2 * (time & 31),
            )
            zone.at_local(clock).to_unix_second()
          }
        }
        times.push(seconds)
      }
    }
    @archivefs.extract(
      members,
      invocation.directory.unwrap_or("."),
      skip_existing=parsed.contains("never-overwrite"),
      junk_paths=parsed.contains("junk-paths"),
      replacement?=if replace {
        Some(i => {
          archive,
          backup: if parsed.contains("backup") {
            Some("~")
          } else {
            None
          },
          newer_than: times.get(i),
          freshen,
        })
      } else {
        None
      },
      on_create=(i, raw_path) => {
        if quiet > 0 {
          return
        }
        let path = if invocation.directory is None && raw_path.has_prefix("./") {
          raw_path[2:].to_owned()
        } else {
          raw_path
        }
        let entry = entries[selected[i]]
        if entry.is_directory() {
          @stdio.stdout.text.write("   creating: " + path + "\n")
        } else {
          progress(
            entry,
            path,
            if invocation.conversion is Auto {
              details.get(selected[i]).map(detail => detail.text)
            } else {
              None
            },
          )
        }
      },
    )
  }
  let missing = report_unmatched(includes, excludes, action)
  if action is Test && quiet < 2 {
    let summary = if !missing.is_empty() {
      "At least one error was detected in " + archive
    } else if selected.is_empty() {
      "Caution:  zero files tested in " + archive
    } else if invocation.all_files {
      "No errors detected in compressed data of " + archive
    } else {
      let n = selected.length()
      "No errors detected in " +
      archive +
      " for the " +
      n.to_string() +
      (if n == 1 { " file tested" } else { " files tested" })
    }
    @stdio.stdout.text.write(summary + ".\n")
  }
  if selected.is_empty() || !missing.is_empty() {
    11
  } else {
    0
  }
}

///|
pub async fn run_main() -> Unit {
  let (status, message) = try unzip(@env.args()[1:]) catch {
    ParameterError(msg) => {
      @stdio.stderr.text.write("error:  " + msg + "\n")
      (10, None)
    }
    @archivefs.ArchiveError(msg) => (1, Some(msg))
    @args.CliError::CliError(option~, message~, ..) =>
      (1, Some(message + ": " + option))
    error => (1, Some(error.to_string()))
  } noraise {
    status => (status, None)
  }
  if message is Some(msg) {
    @stdio.stderr.text.write("unzip: " + msg + "\n")
  }
  if status != 0 {
    @env.exit(status)
  }
}
