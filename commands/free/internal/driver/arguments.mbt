///|
priv struct Settings {
  scale : @memory.Scale
  layout : @memory.Layout
  interval_ms : Int32
  count : Int32?
}

///|
priv enum Request {
  Report(Settings)
  Help
  PackageVersion
  ProcpsVersion
  Usage(String?)
  Invalid(String)
}

///|
fn sample_count(raw : String) -> Int32 raise Failure {
  let diagnostic = "failed to parse count argument: '" + raw + "'"
  let text = raw.trim_start(chars=" \t\n\r\u000B\u000C")
  let digits = if text.has_prefix("+") || text.has_prefix("-") {
    text[1:]
  } else {
    text
  }
  if digits.is_empty() || !digits.iter().all(c => c.is_ascii_digit()) {
    raise Failure::Failure(diagnostic)
  }
  let parsed = @string.parse_int64(text, radix=10) catch {
    _ => raise Failure::Failure(diagnostic + ": Numerical result out of range")
  }
  // procps stores the signed long returned by strtol in an int.
  let count = parsed.to_int()
  if count < 1 {
    raise Failure::Failure(diagnostic + ": Numerical result out of range")
  }
  count
}

///|
fn sample_interval(raw : String) -> Int32 raise Failure {
  let error = "seconds argument failed: '" + raw + "'"
  if raw.is_empty() {
    raise Failure::Failure(error)
  }
  let text = raw.trim_start(chars=" \t\n\r\u000B\u000C")
  let negative = text.has_prefix("-")
  let mut i = if negative || text.has_prefix("+") { 1 } else { 0 }
  let mut value = 0.0
  while i < text.length() && text[i] >= '0' && text[i] <= '9' {
    value = value * 10.0 + (text[i].to_int() - 48).to_double()
    i += 1
  }
  if i < text.length() {
    guard text[i] == '.' || text[i] == ',' else {
      raise Failure::Failure(error + ": Invalid argument")
    }
    i += 1
    let mut place = 0.1
    while i < text.length() && text[i] >= '0' && text[i] <= '9' {
      value += (text[i].to_int() - 48).to_double() * place
      place /= 10.0
      i += 1
    }
    if i != text.length() {
      raise Failure::Failure(error)
    }
  }
  let micros = @float.Float::from_double(value * 1000000.0).to_double()
  if negative || micros < 1.0 {
    raise Failure::Failure(
      "seconds argument `" + raw + "' is not positive number",
    )
  }
  // The pinned Linux ABI passes an unsigned 32-bit microsecond count to usleep.
  let delay = if micros >= 9223372036854775808.0 {
    0L
  } else {
    micros.to_int64().to_uint().to_int64()
  }
  ((delay + 999L) / 1000L).to_int()
}

///|
fn arguments(args : ArrayView[String], posix~ : Bool) -> Request {
  let mut unit : Int32? = None
  let flags : Set[String] = Set([])
  let mut interval = None
  let mut count = None
  let mut action = None
  let operands = @cli.scan_gnu_options(args, option_specs(), posix~, (
    name,
    value,
  ) => {
    action = try {
      match name {
        "help" => Some(Help)
        "version" => Some(PackageVersion)
        "procps-version" => Some(ProcpsVersion)
        _ => {
          match name {
            "human" | "si" | "line" | "wide" | "lohi" | "total" | "committed" =>
              flags.insert(name)
            "count" => count = Some(sample_count(value.unwrap()))
            "seconds" => interval = Some(sample_interval(value.unwrap()))
            _ => {
              if unit is Some(_) {
                raise Failure::Failure(
                  "Multiple unit options don't make sense.",
                )
              }
              unit = Some(
                match name {
                  "bytes" => 0
                  "kibi" | "kilo" => 1
                  "mebi" | "mega" => 2
                  "gibi" | "giga" => 3
                  "tebi" | "tera" => 4
                  _ => 5
                },
              )
              if name is ("kilo" | "mega" | "giga" | "tera" | "peta") {
                flags.insert("si")
              }
            }
          }
          None
        }
      }
    } catch {
      Failure::Failure(message) => Some(Invalid(message))
    }
    action is Some(_)
  }) catch {
    @cli.CliError(message~, ..) => return Usage(Some(message))
  }
  if action is Some(request) {
    return request
  }
  if !operands.is_empty() {
    return Usage(None)
  }
  let decimal = flags.contains("si")
  let scale = if flags.contains("human") {
    @memory.Human(decimal~)
  } else {
    let mut divisor = 1L
    for i = 0; i < unit.unwrap_or(1); i = i + 1 {
      divisor *= if decimal { 1000L } else { 1024L }
    }
    @memory.Fixed(divisor~)
  }
  let layout = if flags.contains("line") {
    @memory.Line
  } else {
    @memory.Table(
      wide=flags.contains("wide"),
      low_high=flags.contains("lohi"),
      total=flags.contains("total"),
      committed=flags.contains("committed"),
    )
  }
  Report({
    scale,
    layout,
    interval_ms: interval.unwrap_or(1000),
    count: if count is None && interval is None {
      Some(1)
    } else {
      count
    },
  })
}
