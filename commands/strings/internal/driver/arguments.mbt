///|
fn normalize(args : ArrayView[String]) -> (Array[String], String?) {
  let result = []
  let mut numeric = None
  let mut options = true
  let mut value = false
  let long_options = option_specs().map(spec => "--" + spec.name)
  for arg in args {
    if !options || value {
      result.push(arg)
      value = false
    } else if arg == "--" {
      result.push(arg)
      options = false
    } else if arg.has_prefix("--") {
      let equals = arg.find("=").unwrap_or(arg.length())
      let name = arg[:equals]
      let expanded = if long_options.contains(name.to_owned()) {
        name.to_owned()
      } else {
        match
          long_options.filter(option => {
            option != "--octal" && option.has_prefix(name)
          }) {
          [only] => only
          _ => name.to_owned()
        }
      }
      result.push(expanded + arg[equals:].to_owned())
      if equals == arg.length() && expanded is ("--help" | "--version") {
        break
      }
      value = equals == arg.length() &&
        expanded
        is ("--bytes"
        | "--encoding"
        | "--radix"
        | "--target"
        | "--output-separator"
        | "--unicode")
    } else if arg.length() > 1 && arg.has_prefix("-") {
      let rest = arg[1:]
      if rest.iter().all(c => c is ('0'..<='9')) {
        numeric = Some(rest.to_owned())
        continue
      }
      let cluster = StringBuilder()
      cluster.write_char('-')
      for i, c in rest {
        match c {
          'h' | 'H' | 'v' | 'V' => {
            cluster.write_char(if c is ('h' | 'H') { 'h' } else { 'v' })
            result.push(cluster.to_string())
            return (result, numeric)
          }
          'e' | 'n' | 's' | 't' | 'T' | 'U' => {
            cluster.write_view(rest[i:])
            value = i + 1 == rest.length()
            break
          }
          _ => cluster.write_char(c)
        }
      }
      result.push(cluster.to_string())
    } else {
      result.push(arg)
    }
  }
  (result, numeric)
}

///|
fn minimum_length(raw : String) -> Int64 raise Failure {
  if raw.is_empty() {
    raise Failure("minimum string length is too small: " + raw)
  }
  let s = raw.trim_start(chars=" \t\n\r\u000b\u000c")
  let negative = s.has_prefix("-")
  let digits = if negative || s.has_prefix("+") { s[1:] } else { s }
  let (radix, digits) = match digits {
    ['0', 'x' | 'X', .. rest] => (16, rest)
    ['0', 'b' | 'B', .. rest] => (2, rest)
    ['0', ..] => (8, digits)
    _ => (10, digits)
  }
  guard !digits.is_empty() &&
    digits
    .iter()
    .all(c => c.is_ascii() && c.is_digit(radix.reinterpret_as_uint())) else {
    raise Failure("invalid integer argument " + raw)
  }
  let n = try @string.parse_uint64(digits, radix~) catch {
    _ => 0xffffffffffffffffUL
  } noraise {
    magnitude => if negative { 0UL - magnitude } else { magnitude }
  }
  if n == 0UL {
    raise Failure("minimum string length is too small: " + raw)
  }
  if n > 0xffffffffUL {
    raise Failure("minimum string length is too big: " + raw)
  }
  if n == 0xffffffffUL {
    raise Failure("minimum string length " + raw + " is too big")
  }
  n.reinterpret_as_int64()
}
