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
) -> Int64 {
  guard !values.is_empty() else { return @ustar.defaults.mtime }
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
  times.last().unwrap().0
}

///|
fn auto_gzip(path : String) -> Bool raise {
  let ext = path.split(".").last().unwrap()
  guard ext != path else { return false }
  match ext {
    "gz" | "tgz" | "taz" => true
    "bz2"
    | "tbz"
    | "tbz2"
    | "tz2"
    | "xz"
    | "txz"
    | "lz"
    | "tlz"
    | "lzma"
    | "lzo"
    | "tzo"
    | "zst"
    | "tzst"
    | "Z"
    | "taZ" =>
      raise @archivefs.ArchiveError(
        "unsupported compression suffix: ." + ext.to_owned(),
      )
    _ => false
  }
}
