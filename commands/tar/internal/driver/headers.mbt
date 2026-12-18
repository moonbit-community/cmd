///|
fn pax_options_for(
  initial : @ustar.PaxOptions,
  input : String,
) -> @ustar.PaxOptions raise {
  let mut pax = initial
  for item in input.split(",") {
    let option = item.trim()
    if option.is_empty() {
      continue
    }
    guard option.split_once("=") is Some((key, value)) else {
      raise TarUsage("Keyword \{option} is unknown or not yet implemented")
    }
    match key.trim() {
      "delete" => {
        let pattern = @fswalk.Glob::compile(value.trim().to_owned())
        let protected_fields = [
          "GNU.sparse.size", "GNU.sparse.name", "GNU.sparse.major", "GNU.sparse.minor",
          "GNU.sparse.realsize", "GNU.sparse.numblocks", "GNU.sparse.numbytes", "GNU.sparse.offset",
          "GNU.dumpdir", "GNU.volume.label", "GNU.volume.filename", "GNU.volume.size",
          "GNU.volume.offset",
        ]
        if protected_fields.any(field => pattern.matches(field)) {
          raise TarUsage("Pattern '\{value}' cannot be used")
        }
        pax.delete.push(pattern)
      }
      "exthdr.name" => {
        let chars = value.iter()
        for c in chars {
          if c == '%' && !(chars.next() is Some('d' | 'f' | '%')) {
            raise @archivefs.ArchiveError(
              "unsupported PAX header name: \{value}",
            )
          }
        }
        pax = { ..pax, header_name: value.to_owned(), }
      }
      "globexthdr.name" => {
        // Single-volume creation emits only the first global header.
        let name = StringBuilder()
        let chars = value.iter()
        for c in chars {
          if c != '%' {
            name.write_char(c)
            continue
          }
          match chars.next() {
            Some('n') => name.write_char('1')
            Some('%') => name.write_char('%')
            _ =>
              raise @archivefs.ArchiveError(
                "unsupported PAX header name: \{value}",
              )
          }
        }
        pax = { ..pax, global_name: name.to_string(), }
      }
      _ => raise @archivefs.ArchiveError("unsupported PAX option: \{option}")
    }
  }
  pax
}

///|
fn owner_field(
  value : String,
  quoting : NameQuoting,
  numeric~ : Bool,
) -> (Int32, Bytes) raise {
  let (name, id) = match value.split_once(":") {
    Some((name, digits)) => (name, digits)
    None if !value.is_empty() && value.iter().all(c => c is ('0'..<='9')) =>
      (value[:0], value[:])
    None => (value[:], "0"[:])
  }
  guard number(id) is Some(n) && n <= 0xffffffffUL else {
    raise TarBytes(
      quoting.name(@utf8.encode(id), colon=true) +
      b": Invalid owner or group ID\ntar: Error is not recoverable: exiting now",
    )
  }
  guard n <= 0o7777777UL else {
    raise @archivefs.ArchiveError(
      "owner or group ID exceeds the tar octal field",
    )
  }
  let stored = if numeric {
    b""
  } else if name.is_empty() && n == 0UL {
    b"root"
  } else {
    @utf8.encode(name)
  }
  guard stored.length() <= 31 else {
    raise @archivefs.ArchiveError("owner or group name exceeds 31 bytes")
  }
  (n.to_int(), stored)
}

///|
fn modification_time(
  value : String,
  zone : @time_zone.Zone,
) -> (Int64, Int32) raise {
  let text = value.trim()
  if text.strip_prefix("@") is Some(epoch) {
    let (whole, fraction) = match epoch.split_once(".") {
      Some((whole, digits)) => {
        guard !digits.is_empty() && digits.iter().all(c => c is ('0'..<='9')) else {
          fail("invalid fraction")
        }
        (
          whole,
          @string.parse_int(
            digits[:digits.length().min(9)].to_owned().pad_end(9, '0'),
            radix=10,
          ),
        )
      }
      None => (epoch, 0)
    }
    guard number(whole) is Some(seconds) && seconds <= 0o77777777777UL else {
      fail("invalid timestamp")
    }
    return (seconds.reinterpret_as_int64(), fraction)
  }
  let utc = match text.strip_suffix(" UTC") {
    Some(date) => Some(date)
    None => text.strip_suffix("Z")
  }
  let date = utc.unwrap_or(text)
  let iso = if date.length() == 10 {
    date.to_owned() + "T00:00:00"
  } else {
    date.to_owned().replace_all(old=" ", new="T")
  }
  let civil : @time.PlainDateTime = @string.FromStr::from_str(iso)
  let seconds = if utc is Some(_) {
    civil.to_unix_second()
  } else {
    zone.at_local(civil).to_unix_second()
  }
  guard seconds >= 0L && seconds <= 0o77777777777L else {
    fail("timestamp outside octal range")
  }
  (seconds, civil.nanosecond())
}

///|
async fn header_time(
  values : Array[String],
  verbose~ : Bool,
  utc~ : Bool,
) -> (Int64, Int32) {
  guard !values.is_empty() else { return (@ustar.defaults.mtime, 0) }
  let zone = @time_zone.load(fallback_utc=true)
  let times = values.map(value => {
    modification_time(value, zone) catch {
      _ =>
        raise @archivefs.ArchiveError("unsupported modification time: " + value)
    }
  })
  if verbose {
    let display = if utc { @time_zone.load(utc=true) } else { zone }
    for i = times.length() - 1; i >= 0; i = i - 1 {
      let (seconds, nanos) = times[i]
      let formatted = @time_zone.format(
        display.at_unix(seconds),
        "%Y-%m-%d %H:%M:%S",
      )
      let fraction = if nanos == 0 {
        ""
      } else {
        "." + nanos.to_string().pad_start(9, '0').trim_end(chars="0").to_owned()
      }
      let result = formatted + fraction
      if result != values[i] {
        @stdio.stderr.text.write(
          "tar: Option --mtime: Treating date '\{values[i]}' as \{result}\n",
        )
      }
    }
  }
  times.last().unwrap()
}

///|
fn archive_suffix(name : StringView) -> (StringView, StringView)? {
  guard name.rev_find(".") is Some(dot) else { return None }
  let ext = name[dot + 1:]
  let stem = name[:dot]
  match ext {
    "tar"
    | "tgz"
    | "taz"
    | "tbz"
    | "tbz2"
    | "tz2"
    | "txz"
    | "tlz"
    | "tzst"
    | "taZ" => Some((stem, ext))
    "gz" | "bz2" | "xz" | "lz" | "lzma" | "lzo" | "zst" | "Z" =>
      Some((stem.strip_suffix(".tar").unwrap_or(stem), ext))
    _ => None
  }
}

///|
fn auto_gzip(path : String) -> Bool raise {
  match archive_suffix(@path.Path(path).basename()) {
    None | Some((_, "tar")) => false
    Some((_, "gz" | "tgz" | "taz")) => true
    Some((_, ext)) =>
      raise @archivefs.ArchiveError(
        "unsupported compression suffix: ." + ext.to_owned(),
      )
  }
}

///|
fn top_directory(parsed : @args.ParsedArgs, path : String) -> String? raise {
  guard parsed.occurrences.get("one-top-level") is Some(values) else {
    return None
  }
  if values.last().unwrap() is Some(directory) {
    return if directory.is_empty() { None } else { Some(directory) }
  }
  guard archive_suffix(@path.Path(path).basename()) is Some((base, _)) &&
    !base.is_empty() else {
    raise TarUsage(
      "Cannot deduce top-level directory name; please set it explicitly with --one-top-level=DIR",
    )
  }
  Some(base.to_owned())
}
