///|
async fn message(archive : String, text : String) -> Unit {
  if archive == "-" {
    @stdio.stderr.text.write(text)
  } else {
    @stdio.stdout.text.write(text)
  }
}

///|
async fn existing_directory(archive : String) -> @zip.Directory? {
  let file = @fs.open(archive, mode=ReadOnly) catch {
    @os_error.OsError(NotFound, ..) => return None
    error => raise error
  }
  defer file.close()
  Some(
    @archivefs.zip_directory(file.size(), range => {
      file
      .at(range.offset().reinterpret_as_int64())
      .read_exactly(range.length())[:]
    }),
  )
}

///|
async fn preview_archive(
  archive : String,
  paths : ArrayView[String],
  parsed : @args.ParsedArgs,
  mode : EditMode,
  quiet~ : Bool,
) -> Unit {
  if paths.is_empty() &&
    mode != Copy &&
    (parsed.contains("include") || parsed.contains("exclude")) {
    raise ZipFailure(
      16, "\nzip error: Invalid command arguments (nothing to select from)\n",
    )
  }
  guard archive != "-" && existing_directory(archive) is Some(directory) else {
    raise ZipFailure(
      18,
      "zip I/O error: No such file or directory\nzip error: File not found or no read permission (" +
      archive +
      ")\n",
    )
  }
  let members = []
  if paths.is_empty() {
    for entry in directory.entries() {
      members.push((entry.name(), entry.uncompressed_size()))
    }
    list_members(archive, "Archive contains", members, quiet~)
    return
  }
  let selected = archive_filter(paths, parsed)
  for entry in directory.entries() {
    if selected(entry.name()) {
      members.push((entry.name(), entry.uncompressed_size()))
    }
  }
  list_members(
    archive,
    if mode == Delete {
      "Would Delete"
    } else {
      "Would Copy"
    },
    members,
    quiet~,
  )
}

///|
async fn show_files(
  archive : String,
  paths : ArrayView[@inputs.Entry],
  mode : EditMode,
  zone : @time_zone.Zone?,
  quiet~ : Bool,
) -> Unit {
  let members = []
  let planned : Map[String, @inputs.Entry] = Map([])
  for item in paths {
    planned[item.name] = item
  }
  if archive != "-" && existing_directory(archive) is Some(directory) {
    for record in directory.entries() {
      let name = record.name()
      guard planned.get(name) is Some(item) else { continue }
      planned.remove(name)
      let previous = {
        date: record.dos_date(),
        time: record.dos_time(),
        size: record.uncompressed_size(),
      }
      if changed(mode, item, Some(previous), zone) {
        members.push((name, item.size()))
      }
    }
  }
  if mode != Freshen {
    for item in paths {
      if planned.contains(item.name) {
        members.push((item.name, item.size()))
      }
    }
  }
  list_members(
    archive,
    if mode == Freshen {
      "Would Freshen"
    } else {
      "Would Add/Update"
    },
    members,
    quiet~,
  )
}

///|
async fn list_members(
  archive : String,
  title : String,
  members : ArrayView[(String, UInt64)],
  quiet~ : Bool,
) -> Unit {
  if !quiet {
    message(archive, title + ":\n")
  }
  let mut total = 0UL
  for (name, size) in members {
    if !quiet {
      message(archive, "  " + name + "\n")
    }
    total += size
  }
  message(
    archive,
    "Total " +
    members.length().to_string() +
    " entries (" +
    total.to_string() +
    " bytes)\n",
  )
}

///|
fn savings(size : Int32, packed : Int32) -> Int32 {
  if size == 0 {
    return 0
  }
  // Info-ZIP truncates towards zero twice, even for negative savings.
  ((200L * (size - packed).to_int64() / size.to_int64() + 1L) / 2L).to_int()
}

///|
fn byte_count(n : Int32) -> String {
  let mut size = n
  let mut unit = 0
  while size >= 10240 {
    size = size >> 10
    unit += 1
  }
  let labels = ["", "K", "M"]
  if size < 1000 {
    return size.to_string() + labels[unit]
  }
  let tenths = (size * 10) >> 10
  "\{tenths / 10}.\{tenths % 10}" + labels[unit + 1]
}

///|
async fn progress(
  archive : String,
  written : ArrayView[@encoding.StoredEntry],
  parsed : @args.ParsedArgs,
  endings : @encoding.LineEndings,
  verbose~ : Bool,
) -> Unit {
  let mut remaining = 0
  for item in written {
    remaining += item.original
  }
  let mut done = 0
  for i, item in written {
    let line = StringBuilder()
    if parsed.contains("display-volume") {
      line.write_string("1>1: ")
    }
    if parsed.contains("display-counts") {
      line.write_string(
        i.to_string().pad_start(3, ' ') +
        "/" +
        (written.length() - i).to_string().pad_start(3, ' ') +
        " ",
      )
    }
    if parsed.contains("display-bytes") {
      line.write_string(
        "[" +
        byte_count(done).pad_start(4, ' ') +
        "/" +
        byte_count(remaining).pad_start(4, ' ') +
        "] ",
      )
    }
    done += item.original
    remaining -= item.original
    line.write_string("  adding: " + item.name)
    if parsed.contains("display-usize") {
      line.write_string(" (" + byte_count(item.original) + ")")
    }
    if !(item.compression is Stored) && !item.text && !(endings is Preserve) {
      let flag = if endings is ToCRLF { "-l" } else { "-ll" }
      line.write_string("\n\tzip warning: has binary so \{flag} ignored\n")
    }
    if verbose {
      if item.compression is Stored && item.original != 0 {
        line.write_char(' ')
      }
      line.write_string("\t(in=\{item.size}) (out=\{item.packed})")
    }
    let action = if item.compression is Deflated {
      "deflated"
    } else {
      "stored"
    }
    line.write_string(" (\{action} \{savings(item.size,item.packed)}%)\n")
    message(archive, line.to_string())
  }
}

///|
async fn totals(
  archive : String,
  written : ArrayView[@encoding.StoredEntry],
) -> Unit {
  let mut size = 0
  let mut packed = 0
  for entry in written {
    size += entry.size
    packed += entry.packed
  }
  message(
    archive,
    "total bytes=\{size}, compressed=\{packed} -> \{savings(size,packed)}% savings\n",
  )
}
