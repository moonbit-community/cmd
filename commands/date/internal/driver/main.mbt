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
    let today = zone.at_unix(@fsops.current_timestamp().seconds).to_plain_date()
    return zone.at_local(@time.PlainTime::from_second_of_day(0).at_date(today))
  }
  if value.has_prefix("@") {
    let (seconds, nanos) = @epoch.parse(value[1:]) catch {
      _ => raise DateError("invalid date '\{value}'")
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
async fn run(args : ArrayView[String]) -> Int32 {
  let parsed = @args.parse(args, option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return 0
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("date \{MODULE_VERSION}\n")
    return 0
  }
  if ["reference", "date", "file", "resolution", "set"]
    .filter(name => parsed.contains(name))
    .length() >
    1 {
    raise DateError(
      "the options to specify dates for printing are mutually exclusive\nTry 'date --help' for more information.",
    )
  }
  let formats = ["rfc-email", "rfc-3339", "iso"].filter(name => {
    parsed.contains(name)
  })
  if formats.length() > 1 {
    raise DateError("conflicting output formats")
  }
  let custom = match parsed.operands {
    [] => None
    [operand] if formats.is_empty() && operand.has_prefix("+") =>
      Some(operand[1:].to_owned())
    _ => raise DateError("extra operand or conflicting output formats")
  }
  if parsed.contains("resolution") {
    // The runtime clock exposes whole milliseconds.
    @stdio.stdout.text.write("0.001000000\n")
    return 0
  }
  let format = if parsed.contains("rfc-email") {
    "%a, %d %b %Y %H:%M:%S %z"
  } else if parsed.last_value("rfc-3339") is Some(precision) {
    match precision {
      "date" => "%F"
      "seconds" => "%F %T%:z"
      "ns" => "%F %T.%N%:z"
      _ => raise DateError("invalid RFC 3339 precision '" + precision + "'")
    }
  } else if parsed.occurrences.get("iso") is Some([.., precision]) {
    iso_format(precision.unwrap_or(DEFAULT_ISO))
  } else {
    custom.unwrap_or("%a %b %e %H:%M:%S %Z %Y")
  }
  let zone = @time_zone.load(utc=parsed.contains("utc"))
  let debug = parsed.contains("debug")
  if parsed.last_value("file") is Some(path) {
    return render_file(path, zone, format, debug)
  }
  let instant = match
    parsed.last_value(if parsed.contains("set") { "set" } else { "date" }) {
    Some(value) => parse_instant(value, zone)
    None => {
      let stamp = match parsed.last_value("reference") {
        Some(path) => @fsops.read_file_timestamp(path, ModificationTime)
        None => @fsops.current_timestamp()
      }
      zone.at_unix(stamp.seconds, nanosecond=stamp.nanoseconds)
    }
  }
  if parsed.contains("set") {
    raise DateError("setting the system clock is unavailable")
  }
  print_instant(instant, zone, format, debug)
  0
}

///|
pub async fn run_main() -> Unit {
  let status = run(@env.args()[1:]) catch {
    error => {
      let message = match error {
        @args.CliError::CliError(kind=UnknownOption, option~, message~) =>
          @args.with_help_hint("date", "\{message}: '\{option}'")
        @args.CliError::CliError(option~, message~, ..) =>
          message + ": '" + option + "'"
        DateError(message) | @time_zone.FormatError(message) => message
        _ => error.to_string()
      }
      @stdio.stderr.text.write("date: \{message}\n")
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
