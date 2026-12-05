///|
pub(all) enum Size {
  Exact(Int64)
  Add(Int64)
  Subtract(Int64)
  AtMost(Int64)
  AtLeast(Int64)
  RoundDown(Int64)
  RoundUp(Int64)
}

///|
pub const USAGE_HINT : String = "\nTry 'truncate --help' for more information."

///|
fn invalid_number(raw : StringView, overflow~ : Bool = false) -> Error {
  Failure(
    "Invalid number: " +
    @quoting.locale_quote(@utf8.encode(raw)) +
    (if overflow { ": Value too large for defined data type" } else { "" }),
  )
}

///|
pub fn parse(text : String, previous? : Size) -> Size raise {
  let space = " \t\n\r\u000b\u000c"
  let text = text.trim_start(chars=space)
  let mut mode = match previous {
    Some(Add(_) | Subtract(_)) => '+'
    Some(AtMost(_)) => '<'
    Some(AtLeast(_)) => '>'
    Some(RoundDown(_)) => '/'
    Some(RoundUp(_)) => '%'
    _ => '='
  }
  let raw = if text.length() > 0 && text[0] is ('<' | '>' | '/' | '%') {
    mode = text[0].unsafe_to_char()
    text[1:].trim_start(chars=space)
  } else {
    text
  }
  let signed = raw.length() > 0 && raw[0] is ('+' | '-')
  let digits = if signed {
    guard mode == '=' else {
      raise Failure("multiple relative modifiers specified" + USAGE_HINT)
    }
    mode = raw[0].unsafe_to_char()
    raw[1:]
  } else {
    raw
  }
  let mut end = 0
  while end < digits.length() && digits[end] is ('0'..<='9') {
    end += 1
  }
  let suffix = digits[end:]
  guard end > 0 || (!signed && !suffix.is_empty()) else {
    raise invalid_number(raw)
  }
  let (base, power) = if suffix.is_empty() {
    (1UL, 0)
  } else {
    let power = match suffix[0] {
      'k' | 'K' => 1
      'm' | 'M' => 2
      'g' | 'G' => 3
      't' | 'T' => 4
      'P' => 5
      'E' => 6
      'Z' => 7
      'Y' => 8
      'R' => 9
      'Q' => 10
      _ => raise invalid_number(raw)
    }
    let base = match suffix[1:] {
      "" | "iB" => 1024UL
      "B" | "D" => 1000UL
      _ => raise invalid_number(raw)
    }
    (base, power)
  }
  let limit = if mode == '-' {
    9223372036854775808UL
  } else {
    9223372036854775807UL
  }
  let mut magnitude = if end == 0 { 1UL } else { 0UL }
  for n in digits[:end] {
    let digit = (n.to_int() - '0'.to_int()).to_uint64()
    guard magnitude <= (limit - digit) / 10UL else {
      raise invalid_number(raw, overflow=true)
    }
    magnitude = magnitude * 10UL + digit
  }
  for j = 0; j < power; j = j + 1 {
    guard magnitude <= limit / base else {
      raise invalid_number(raw, overflow=true)
    }
    magnitude *= base
  }
  // Every valid starting length is at most INT64_MAX; both largest negative
  // adjustments therefore clamp the result to zero.
  let size = magnitude.min(9223372036854775807UL).reinterpret_as_int64()
  match mode {
    '+' => Add(size)
    '-' => Subtract(size)
    '<' => AtMost(size)
    '>' => AtLeast(size)
    '/' | '%' if size == 0L => raise Failure("division by zero")
    '/' => RoundDown(size)
    '%' => RoundUp(size)
    _ => Exact(size)
  }
}

///|
fn Size::zero_units(self : Size) -> Bool {
  self is (Exact(0L) | Add(0L) | Subtract(0L) | AtMost(0L) | AtLeast(0L))
}

///|
pub(all) suberror SizeOverflow {
  SizeOverflow
}

///|
pub fn target(request : Size, old : Int64) -> Int64 raise {
  match request {
    Exact(n) => n
    Add(n) => {
      guard n <= 9223372036854775807L - old else { raise SizeOverflow }
      old + n
    }
    Subtract(n) => (old - n).max(0L)
    AtMost(n) => old.min(n)
    AtLeast(n) => old.max(n)
    RoundDown(n) => old - old % n
    RoundUp(n) =>
      if old % n == 0L {
        old
      } else {
        target(Add(n - old % n), old)
      }
  }
}

///|
pub async fn apply(
  request : Size,
  path : String,
  no_create~ : Bool,
  io_blocks~ : Bool = false,
  reference? : Int64,
) -> Unit {
  let existing = try @fs.kind(path) catch {
    @os_error.OsError(NotFound, ..) => None
    error => raise error
  } noraise {
    kind => Some(kind)
  }
  match existing {
    None if no_create => return
    None | Some(Regular) => ()
    _ => raise Failure("expected a regular file")
  }
  guard !io_blocks || request.zero_units() else {
    raise Failure("preferred I/O block size is unavailable")
  }
  let request = if reference is Some(base) {
    Exact(target(request, base))
  } else if request is AtMost(0L) {
    Exact(0L)
  } else {
    request
  }
  let mode : @fs.CreateMode = match (request, no_create) {
    (Exact(0L), true) => TruncateExisting
    (Exact(0L), false) => CreateOrTruncate
    (_, true) => OpenExisting
    (_, false) => OpenOrCreate
  }
  let file = @fs.open(path, mode=WriteOnly, create_mode=mode, permission=0o666) catch {
    @os_error.OsError(NotFound, ..) if no_create => return
    error => raise error
  }
  defer file.close()
  if request is Exact(0L) {
    return
  }
  guard file.kind() is Regular else { raise Failure("expected a regular file") }
  let old = file.size()
  let length = match request {
    Exact(n) => n
    _ => target(request, old)
  }
  guard length >= old else {
    raise Failure("shrinking this open file requires handle truncation")
  }
  if length > old {
    file.at(length - 1L).write(b"\x00")
  }
}

///|
pub async fn reference_size(path : String) -> Int64 {
  let kind = @fs.kind(path) catch {
    @os_error.OsError(NotFound, ..) =>
      raise Failure(
        "cannot stat " +
        @quoting.locale_quote(@utf8.encode(path)) +
        ": No such file or directory",
      )
    err => raise err
  }
  guard kind is Regular else {
    raise Failure("expected a regular reference file")
  }
  @fs.file_size(@fs.realpath(path))
}
