///|
priv enum FollowMode {
  Once
  Descriptor
  Name
}

///|
priv struct Options {
  sources : Array[String]
  count : CountSpec
  bytes : Bool
  delimiter : Byte
  headers : Bool
  follow : FollowMode
  retry : Bool
  debug : Bool
  writers : Array[Int32]
  interval_ms : Int32
  max_unchanged : Int64
}

///|
priv enum Invocation {
  Help
  Version
  Run(Options)
}

///|
priv enum Quantity {
  Lines
  Bytes
  Pid
  Unchanged
}

///|
fn Quantity::invalid(
  self : Quantity,
  text : String,
  range~ : Bool = false,
) -> Failure {
  let what = match self {
    Lines => "number of lines"
    Bytes => "number of bytes"
    Pid => "PID"
    Unchanged => "maximum number of unchanged stats between opens"
  }
  let suffix = if range && @async.platform is MacOS {
    ": Value too large to be stored in data type"
  } else if range {
    ": Value too large for defined data type"
  } else {
    ""
  }
  Failure("invalid " + what + ": " + @quoting.locale_word(text) + suffix)
}

///|
/// GNU tail clamps large counts but rejects an out-of-range PID. Counts
/// use decimal digits even with a leading zero, unlike block sizes.
fn Quantity::parse(self : Quantity, raw : String) -> Int64 raise Failure {
  let text = raw.trim_start(chars=" \t\n\r\u000b\u000c")
  let digits = match text {
    ['+', .. rest] => rest
    ['-', .. rest] if !(self is Pid) => rest
    _ => text
  }
  let mut end = 0
  while end < digits.length() && digits[end] is ('0'..<='9') {
    end += 1
  }
  let suffix = digits[end:]
  let mut n = if end > 0 {
    @string.parse_int64(digits[:end], radix=10) catch {
      _ => @int64.MAX_VALUE
    }
  } else if !suffix.is_empty() && raw[:] == suffix {
    1L
  } else {
    raise self.invalid(raw)
  }
  if !suffix.is_empty() {
    guard self is (Lines | Bytes) else { raise self.invalid(raw) }
    let (base, power) = if suffix == "b" {
      (512L, 1)
    } else {
      let power = match suffix[0] {
        'k' | 'K' => 1
        'm' | 'M' => 2
        _ => {
          guard "GTPEZYRQ".find(suffix[0:1]) is Some(index) else {
            raise self.invalid(raw)
          }
          index + 3
        }
      }
      let base = match suffix[1:] {
        "" | "iB" => 1024L
        "B" | "D" => 1000L
        _ => raise self.invalid(raw)
      }
      (base, power)
    }
    for _ in 0..<power {
      if n > @int64.MAX_VALUE / base {
        n = @int64.MAX_VALUE
        break
      }
      n *= base
    }
  }
  if (text is ['-', ..] && n != 0) || (self is Pid && n > 2147483647L) {
    raise self.invalid(raw, range=true)
  }
  n
}

///|
fn interval(text : String) -> Int32 raise Failure {
  let (value, end, _) = @numfmt.parse_prefix(text, Binary64)
  let invalid = fn() {
    Failure("invalid number of seconds: " + @quoting.locale_word(text))
  }
  guard end > 0 && end == text.length() else { raise invalid() }
  let seconds = match value {
    Infinity(false) => return 2147483647
    Finite(negative, significand, exponent) => {
      let seconds = @math.scalbn(significand.to_double(), exponent)
      if negative && seconds != 0 {
        raise invalid()
      }
      seconds
    }
    _ => raise invalid()
  }
  let ms = (seconds * 1000.0).ceil()
  if ms >= 2147483647.0 {
    2147483647
  } else {
    ms.to_int().max(1)
  }
}

///|
/// The historical [+|-]NUM[bcl][f] form is a single option followed by
/// at most one operand. A second option switches back to ordinary parsing.
fn historical(args : ArrayView[String]) -> Array[String]? {
  guard args.length() == 1 ||
    (args.length() == 2 && (args[1] == "-" || !args[1].has_prefix("-"))) ||
    (args.length() >= 2 && args.length() <= 3 && args[1] == "--") else {
    return None
  }
  let arg = args[0]
  guard arg is ['-' | '+', .. body] else { return None }
  // POSIX.1-2001 reserved a leading '+' for filenames. The system
  // default on macOS still selects that version.
  if arg[0] == '+' || arg == "-" || arg == "-c" {
    let default_version = if @async.platform is MacOS { 200112 } else { 200809 }
    let version = match @env.get_env_var("_POSIX2_VERSION") {
      Some(v) =>
        @string.parse_int(v.trim_start(), radix=10) catch {
          _ => default_version
        }
      None => default_version
    }
    if version >= 200112 && (arg[0] == '-' || version < 200809) {
      return None
    }
  }
  let mut end = 0
  while end < body.length() && body[end] is ('0'..<='9') {
    end += 1
  }
  let (unit, follow) = match body[end:] {
    [.. unit, 'f'] => (unit, true)
    rest => (rest, false)
  }
  guard unit is ("" | "b" | "c" | "l") else { return None }
  let digits = if end == 0 {
    DEFAULT_LINES.to_string()
  } else {
    body[:end].to_owned()
  }
  let value = (if arg[0] == '+' { "+" } else { "" }) +
    digits +
    (if unit == "b" { "b" } else { "" })
  let expanded = [if unit is ("b" | "c") { "-c" } else { "-n" }, value]
  if follow {
    expanded.push("-f")
  }
  expanded.append(args[1:])
  Some(expanded)
}

///|
fn parse_arguments(args : ArrayView[String]) -> Invocation raise Failure {
  let args = match historical(args) {
    Some(expanded) => expanded[:]
    None => args
  }
  let mut count : CountSpec = Last(DEFAULT_LINES.to_int64())
  let mut bytes = false
  let mut delimiter = b'\n'
  let mut headers = None
  let mut follow : FollowMode = Once
  let mut retry = false
  let mut debug = false
  let writers : Array[Int32] = []
  let mut interval_ms = DEFAULT_SLEEP_INTERVAL
  let mut max_unchanged = DEFAULT_MAX_UNCHANGED.to_int64()
  let events = []
  let mut syntax_error = None
  let sources = @cli.scan_gnu_options(
    args,
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    exact_only=["--follow-name"],
    (name, value) => {
      events.push((name, value))
      name is ("help" | "version")
    },
  ) catch {
    @cli.CliError(kind=UnknownOption, option~, ..) if option is ['0'..<='9'] => {
      syntax_error = Some(
        Failure("option used in invalid context -- " + option),
      )
      []
    }
    @cli.CliError(message~, ..) => {
      syntax_error = Some(usage_error(message))
      []
    }
  }
  for (name, value) in events {
    match name {
      "help" => return Help
      "version" => return Version
      "quiet" | "verbose" => headers = Some(name == "verbose")
      "zero-terminated" => delimiter = b'\x00'
      "follow-descriptor" => follow = Descriptor
      "follow" => {
        let mode = @cli.gnu_choice("--follow", value.unwrap_or("descriptor"), [
          ["descriptor"],
          ["name"],
        ]) catch {
          @cli.CliError(message~, ..) => raise usage_error(message)
        }
        follow = if mode == "name" { Name } else { Descriptor }
      }
      "follow-name" => {
        follow = Name
        retry = true
      }
      "retry" => retry = true
      "debug" => debug = true
      "pid" => writers.push(Quantity::Pid.parse(value.unwrap()).to_int())
      "max-unchanged-stats" =>
        max_unchanged = Quantity::Unchanged.parse(value.unwrap())
      "sleep-interval" => interval_ms = interval(value.unwrap())
      "lines" | "bytes" => {
        bytes = name == "bytes"
        let text = value.unwrap()
        let unit : Quantity = if bytes { Bytes } else { Lines }
        let n = unit.parse(
          if text is ['-', .. rest] {
            rest.to_owned()
          } else {
            text
          },
        )
        // Once a leading + selects the origin, subsequent counts keep it.
        count = if text.has_prefix("+") || count is FromStart(_) {
          FromStart(n.max(1L))
        } else {
          Last(n)
        }
      }
      _ => abort("unexpected tail option")
    }
  }
  if syntax_error is Some(error) {
    raise error
  }
  if sources.is_empty() {
    sources.push("-")
  }
  Run({
    sources,
    count,
    bytes,
    delimiter,
    headers: headers.unwrap_or(sources.length() > 1),
    follow,
    retry,
    debug,
    writers,
    interval_ms,
    max_unchanged,
  })
}

///|
fn usage_error(message : String) -> Failure {
  Failure(message + "\nTry 'tail --help' for more information.")
}
