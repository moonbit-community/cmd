///|
priv enum Action {
  Names
  Comment
  List
  Pipe
  Test
  Extract
}

///|
async fn unzip(args : ArrayView[String]) -> Int32 {
  let invocation = parse_args(args)
  let parsed = invocation.options
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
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
  let actions = ["names", "pipe", "test"].filter(name => parsed.contains(name))
  let action : Action = if parsed.contains("comment") {
    Comment
  } else {
    match actions {
      [] if parsed.contains("list") || parsed.contains("verbose") => List
      [] => Extract
      ["names"] => Names
      ["pipe"] => Pipe
      ["test"] => Test
      _ => raise @archivefs.ArchiveError("choose one of -Z1, -p or -t")
    }
  }
  if invocation.directory is Some(_) && !(action is Extract) {
    let warning = "caution:  not extracting; -d ignored\n"
    if action is Test {
      @stdio.stdout.text.write(warning)
    } else {
      @stdio.stderr.text.write(warning)
    }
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
  if action is (Test | Extract | Comment | List) && quiet == 0 {
    @stdio.stdout.text.write("Archive:  " + archive + "\n")
    @listing.print_comment(directory.comment())
  } else if action is Comment {
    @listing.print_comment(directory.comment())
  }
  if action is Comment {
    return 0
  }
  if directory.entries().is_empty() {
    let warning = "warning [" + archive + "]:  zipfile is empty\n"
    match action {
      Names => @stdio.stdout.text.write("Empty zipfile.\n")
      Test => @stdio.stdout.text.write(warning)
      _ => @stdio.stderr.text.write(warning)
    }
    return 1
  }
  let insensitive = parsed.contains("ignore-case")
  let includes = @selection.Patterns::new(invocation.includes, insensitive~)
  let excludes = @selection.Patterns::new(invocation.excludes, insensitive~)
  let selected : Array[Int32] = []
  let entries = directory.entries()
  let mut remaining = @archivefs.MAX_BYTES.to_uint64()
  for index, entry in entries {
    if !invocation.includes.is_empty() || !invocation.excludes.is_empty() {
      let bytes = @utf8.encode(entry.name())
      if !invocation.includes.is_empty() && !includes.credit(bytes) {
        continue
      }
      if !invocation.excludes.is_empty() && excludes.credit(bytes) {
        continue
      }
    }
    if !(action is (Names | List)) {
      let size = entry.uncompressed_size()
      guard size <= remaining else {
        raise @archivefs.ArchiveError("uncompressed size limit exceeded")
      }
      remaining -= size
    }
    selected.push(index)
  }
  if action is List {
    @listing.table(
      directory,
      selected,
      source.size().to_int(),
      (offset, n) => source.read_at(offset, n),
      verbose=parsed.contains("verbose") ||
        parsed.order.filter(name => name == "list").length() > 1,
      quiet~,
    )
    return if selected.is_empty() { 11 } else { 0 }
  }
  let members : Array[@archivefs.Member] = []
  let scratch = FixedArray::make(
    if action is Names {
      0
    } else {
      65536
    },
    b'\x00',
  )
  for index in selected {
    let entry = entries[index]
    let name = entry.name()
    match action {
      Comment | List => ()
      Names => @stdio.stdout.text.write(name + "\n")
      Pipe => {
        if special_entry(entry) {
          raise @archivefs.ArchiveError("unsupported archive member: " + name)
        }
        source.read_entry(directory, index, scratch, bytes => {
          @stdio.stdout.write(bytes)
        })
      }
      Test => {
        source.read_entry(directory, index, scratch, _ => ())
        if quiet == 0 {
          let padding = " ".repeat((22 - name.length()).max(0))
          @stdio.stdout.text.write("    testing: " + name + padding + "   OK\n")
        }
      }
      Extract => {
        let data = @buffer.Buffer()
        source.read_entry(directory, index, scratch, bytes => {
          data.write_bytesview(bytes)
        })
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
    @archivefs.extract(
      members,
      invocation.directory.unwrap_or("."),
      skip_existing=parsed.contains("never-overwrite"),
      junk_paths=parsed.contains("junk-paths"),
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
          let verb = if entry.method_id() == 0 {
            " extracting: "
          } else {
            "  inflating: "
          }
          let pad = " ".repeat((22 - @utf8.encode(path).length()).max(0) + 2)
          @stdio.stdout.text.write(verb + path + pad + "\n")
        }
      },
    )
  }
  let missing = includes.unmatched()
  for
    (prefix, names) in [
      ("filename", missing),
      ("excluded filename", excludes.unmatched()),
    ] {
    for name in names {
      let warning = "caution: " + prefix + " not matched:  " + name + "\n"
      if action is Test {
        @stdio.stdout.text.write(warning)
      } else {
        @stdio.stderr.text.write(warning)
      }
    }
  }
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
  if selected.is_empty() || (!missing.is_empty() && !(action is Names)) {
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
    @cli.CliError(option~, message~, ..) => (1, Some(message + ": " + option))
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
