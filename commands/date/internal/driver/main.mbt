///|
priv suberror DateError {
  DateError(String)
}

///|
fn split_zone(value : String) -> (String, Int32?) raise {
  lexmatch value[:] with longest {
    (re"^.*[0-9]" as date) + re"[ \t]*([zZ]|[Uu][Tt][Cc]?|[Gg][Mm][Tt])$" =>
      (date.to_owned(), Some(0))
    (re"^.*:[0-9:.,]+" as date) +
    re"[ \t]*(([Uu][Tt][Cc]?|[Gg][Mm][Tt])[ \t]*)?" +
    (re"[+\-]" as sign) +
    (re"([0-9]{1,4}|[0-9]{1,2}:[0-9]{1,2})$" as offset) => {
      let minutes = match offset.split_once(":") {
        Some((hours, minutes)) =>
          @string.parse_int(hours, radix=10) * 60 +
          @string.parse_int(minutes, radix=10)
        None => {
          let digits = @string.parse_int(offset, radix=10)
          if offset.length() <= 2 {
            digits * 60
          } else {
            digits / 100 * 60 + digits % 100
          }
        }
      }
      guard minutes <= 24 * 60 else {
        raise DateError("invalid date '\{value}'")
      }
      (
        date.to_owned(),
        Some(if sign == '-' { -minutes * 60 } else { minutes * 60 }),
      )
    }
    _ => (value, None)
  }
}

///|
fn parse_instant(
  value : String,
  zone : @time_zone.Zone,
) -> @time.ZonedDateTime raise {
  let value = value.trim().to_owned()
  if value.is_empty() {
    let today = zone
      .at_unix(@env.now().reinterpret_as_int64() / 1000L)
      .to_plain_date()
    return zone.at_local(@time.PlainTime::from_second_of_day(0).at_date(today))
  }
  if value.has_prefix("@") {
    let text = value[1:].to_owned()
    let parts = text.split(".").map(p => p.to_owned()).collect()
    guard parts.length() <= 2 else {
      raise DateError("invalid date '\{value}'")
    }
    let mut seconds = @string.parse_int64(parts[0])
    let mut nanos = 0
    if parts.length() == 2 {
      let fraction = parts[1]
      guard fraction.length() >= 1 &&
        fraction.length() <= 9 &&
        fraction.iter().all(c => c is ('0'..<='9')) else {
        raise DateError("invalid fractional timestamp")
      }
      nanos = @string.parse_int(fraction + "0".repeat(9 - fraction.length()))
      if text.has_prefix("-") && nanos > 0 {
        guard seconds > -9223372036854775808L else {
          raise DateError("timestamp out of range")
        }
        seconds -= 1L
        nanos = 1000000000 - nanos
      }
    }
    zone.at_unix(seconds, nanosecond=nanos)
  } else {
    let (date, offset) = split_zone(value)
    let normalized = date
      .replace(old=" ", new="T")
      .replace(old="t", new="T")
      .replace(old=",", new=".")
    let normalized = if normalized.contains("T") {
      normalized
    } else {
      normalized + "T00:00:00"
    }
    let normalized = match normalized.split_once(".") {
      Some((whole, digits)) if digits.length() > 9 &&
        digits.iter().all(c => c is ('0'..<='9')) =>
        whole.to_owned() + "." + digits[:9].to_owned()
      _ => normalized
    }
    let normalized = if normalized.length() == 16 && normalized[13] == ':' {
      normalized + ":00"
    } else {
      normalized
    }
    let plain : @time.PlainDateTime = @string.from_str(normalized) catch {
      _ => raise DateError("invalid date '\{value}'")
    }
    match offset {
      None => zone.at_local(plain)
      Some(seconds) =>
        zone.at_unix(
          plain.to_unix_second() - seconds.to_int64(),
          nanosecond=plain.nanosecond(),
        )
    }
  }
}

///|
fn normalize_args(raw : ArrayView[String]) -> Array[String] {
  let args : Array[String] = []
  let mut options = true
  let mut value_next = false
  for arg in raw {
    if value_next || !options {
      args.push(arg)
      value_next = false
      continue
    }
    if arg == "--" {
      options = false
    }
    if options && arg == "--universal" {
      args.push("--utc")
    } else if options && (arg == "--iso-8601" || arg == "--iso") {
      args.push("--iso=date")
    } else if options && arg.has_prefix("--iso-8601=") {
      args.push("--iso=" + arg[11:].to_owned())
    } else if options && arg == "-I" {
      args.push("--iso=date")
    } else if options && arg.has_prefix("-I") && arg.length() > 2 {
      args.push("--iso=" + arg[2:].to_owned())
    } else {
      args.push(arg)
    }
    if options {
      value_next = ["--date", "--reference", "--rfc-3339", "--file", "--set"].contains(
        arg,
      )
      if arg.has_prefix("-") && !arg.has_prefix("--") && !arg.has_prefix("-I") {
        for offset in 1..<arg.length() {
          if arg[offset] is ('d' | 'r' | 'f' | 's') {
            value_next = offset + 1 == arg.length()
            break
          }
        }
      }
    }
  }
  args
}

///|
fn iso_format(value : String) -> String raise DateError {
  match value {
    "date" | "" => "%Y-%m-%d"
    "hours" => "%Y-%m-%dT%H%:z"
    "minutes" => "%Y-%m-%dT%H:%M%:z"
    "seconds" => "%Y-%m-%dT%H:%M:%S%:z"
    "ns" => "%Y-%m-%dT%H:%M:%S,%N%:z"
    _ => raise DateError("invalid ISO-8601 precision '\{value}'")
  }
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args.length() == 1 && metadata_args[0] == "--version" {
    @stdio.stdout.text.write("date \{MODULE_VERSION}\n")
    return
  }
  let parsed = @cli.parse(normalize_args(@env.args()[1:]), option_specs()) catch {
    @cli.CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("date: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("date \{MODULE_VERSION}\n")
    return
  }
  if ["reference", "date", "file", "resolution", "set"]
    .filter(name => parsed.contains(name))
    .length() >
    1 {
    @stdio.stderr.text.write(
      "date: the options to specify dates for printing are mutually exclusive\nTry 'date --help' for more information.\n",
    )
    @env.exit(1)
    return
  }
  if ["rfc-email", "rfc-3339", "iso"]
    .filter(name => parsed.contains(name))
    .length() >
    1 {
    @stdio.stderr.text.write("date: conflicting output formats\n")
    @env.exit(1)
    return
  }
  if parsed.operands.length() > 1 ||
    parsed.operands.any(arg => !arg.has_prefix("+")) ||
    (
      !parsed.operands.is_empty() &&
      (
        parsed.contains("rfc-email") ||
        parsed.contains("iso") ||
        parsed.contains("rfc-3339")
      )
    ) {
    @stdio.stderr.text.write(
      "date: extra operand or conflicting output formats\n",
    )
    @env.exit(1)
    return
  }
  if parsed.contains("resolution") {
    // The runtime clock exposes whole milliseconds.
    @stdio.stdout.text.write("0.001000000\n")
    return
  }
  let format = if parsed.contains("rfc-email") {
    "%a, %d %b %Y %H:%M:%S %z"
  } else if parsed.last_value("rfc-3339") is Some(precision) {
    match precision {
      "date" => "%F"
      "seconds" => "%F %T%:z"
      "ns" => "%F %T.%N%:z"
      _ => {
        @stdio.stderr.text.write(
          "date: invalid RFC 3339 precision '" + precision + "'\n",
        )
        @env.exit(1)
        return
      }
    }
  } else if parsed.contains("iso") {
    iso_format(parsed.last_value("iso").unwrap_or(DEFAULT_ISO)) catch {
      DateError(message) => {
        @stdio.stderr.text.write("date: \{message}\n")
        @env.exit(1)
        return
      }
    }
  } else if parsed.operands.length() == 1 && parsed.operands[0].has_prefix("+") {
    parsed.operands[0][1:].to_owned()
  } else if parsed.operands.is_empty() {
    "%a %b %e %H:%M:%S %Z %Y"
  } else {
    @stdio.stderr.text.write("date: extra operand\n")
    @env.exit(1)
    return
  }
  let zone = @time_zone.load(utc=parsed.contains("utc")) catch {
    err => {
      @stdio.stderr.text.write("date: \{err}\n")
      @env.exit(1)
      return
    }
  }
  if parsed.last_value("file") is Some(path) {
    let status = render_file(path, zone, format, parsed.contains("debug")) catch {
      DateError(message) | @time_zone.FormatError(message) => {
        @stdio.stderr.text.write("date: \{message}\n")
        1
      }
      err => {
        @stdio.stderr.text.write("date: \{err}\n")
        1
      }
    }
    if status != 0 {
      @env.exit(status)
    }
    return
  }
  let instant = try {
    let value = match
      parsed.last_value(if parsed.contains("set") { "set" } else { "date" }) {
      Some(value) => parse_instant(value, zone)
      None if parsed.last_value("reference") is Some(path) => {
        let stamp = @fsops.read_file_timestamp(path, ModificationTime)
        zone.at_unix(stamp.seconds, nanosecond=stamp.nanoseconds)
      }
      None => {
        let milliseconds = @env.now().reinterpret_as_int64()
        zone.at_unix(
          milliseconds / 1000L,
          nanosecond=(milliseconds % 1000L).to_int() * 1000000,
        )
      }
    }
    value
  } catch {
    DateError(message) => {
      @stdio.stderr.text.write("date: \{message}\n")
      @env.exit(1)
      return
    }
    err => {
      @stdio.stderr.text.write("date: \{err}\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("set") {
    @stdio.stderr.text.write("date: setting the system clock is unavailable\n")
    @env.exit(1)
    return
  }
  if parsed.contains("debug") {
    debug_instant(instant, format)
  }
  let rendered = @time_zone.format(
    instant,
    format,
    abbreviation=zone.abbreviation(instant.to_unix_second()),
  ) catch {
    @time_zone.FormatError(message) => {
      @stdio.stderr.text.write("date: \{message}\n")
      @env.exit(1)
      return
    }
    err => {
      @stdio.stderr.text.write("date: \{err}\n")
      @env.exit(1)
      return
    }
  }
  @stdio.stdout.text.write(rendered + "\n")
}
