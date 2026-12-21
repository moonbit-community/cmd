///|
async fn Source::extract(
  self : Source,
  archive : String,
  directory : @zip.Directory,
  selected : ArrayView[Int32],
  invocation : Invocation,
  quiet~ : Int32,
) -> Unit {
  let parsed = invocation.options
  let entries = directory.entries()
  let members : Array[@archivefs.Member] = []
  let scratch = FixedArray::make(65536, b'\x00')
  let freshen = parsed.contains("freshen")
  let check_time = freshen || parsed.contains("update")
  let replace = check_time ||
    parsed.contains("overwrite") ||
    parsed.contains("backup")
  let details = if check_time || invocation.conversion is Auto {
    self.details(directory)
  } else {
    []
  }
  fn marked_text(index : Int32) -> Bool? {
    if invocation.conversion is Auto {
      Some(details[index].text)
    } else {
      None
    }
  }
  // Verify every selected payload before creating any destination.
  for index in selected {
    let entry = entries[index]
    let text = invocation.conversion is Text || marked_text(index) == Some(true)
    let data = FixedArray::make(entry.uncompressed_size().to_int(), b'\x00')
    let mut used = 0
    self.read_entry(
      directory,
      index,
      scratch,
      bytes => {
        data.blit_from_bytesview(used, bytes)
        used += bytes.length()
      },
      text~,
    )
    let content : @archivefs.Content = if special_entry(entry) {
      Special
    } else if entry.is_directory() {
      Directory
    } else {
      Regular(data.unsafe_reinterpret_as_bytes()[:used])
    }
    members.push({ name: invocation.names.name(entry), content, })
  }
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
        progress(entry, path, marked_text(selected[i]))
      }
    },
  )
}
