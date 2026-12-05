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
async fn show_files(
  archive : String,
  paths : ArrayView[@inputs.Entry],
  only_archive~ : Bool,
  quiet~ : Bool,
) -> Unit {
  let existing = if archive == "-" { None } else { existing_directory(archive) }
  if only_archive && existing is None {
    raise ZipFailure(
      18,
      "zip I/O error: No such file or directory\nzip error: File not found or no read permission (" +
      archive +
      ")\n",
    )
  }
  let members : Array[(String, UInt64)] = []
  let planned : Map[String, @inputs.Entry] = Map([])
  for item in paths {
    planned[item.name] = item
  }
  if existing is Some(directory) {
    for record in directory.entries() {
      let name = record.name()
      if only_archive {
        members.push((name, record.uncompressed_size()))
      } else if planned.get(name) is Some(item) {
        members.push((name, item.size()))
        planned.remove(name)
      }
    }
  }
  for item in paths {
    if planned.contains(item.name) {
      members.push((item.name, item.size()))
    }
  }
  if !quiet {
    message(
      archive,
      if only_archive {
        "Archive contains:\n"
      } else {
        "Would Add/Update:\n"
      },
    )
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
