///|
priv struct Signature {
  arity : Int32
  text_mask : Int32
}

///|
fn signature(fmt : Bytes, name : String) -> Signature {
  match name {
    "pfkey" | "pfloc" | "pfx" | "pln" => return { arity: 2, text_mask: 2, }
    "pfxl" => return { arity: 3, text_mask: 6, }
    "Cs" => return { arity: 1, text_mask: 1, }
    "Ms" => return { arity: 2, text_mask: 3, }
    _ => ()
  }
  let mut arity = 0
  let mut implicit = 0
  let mut depth = -1
  let mut last = 0
  let mut text_mask = 0
  let mut i = 0
  while i < fmt.length() {
    if fmt[i] != b'%' {
      i += 1
      continue
    }
    i += 1
    while i < fmt.length() &&
          fmt[i] is (b':' | b'#' | b' ' | b'.' | b'0'..<=b'9') {
      i += 1
    }
    guard i < fmt.length() else { break }
    match fmt[i] {
      b'p' if i + 1 < fmt.length() && fmt[i + 1] is (b'1'..<=b'9') => {
        i += 1
        last = fmt[i].to_int() - b'0'.to_int()
        arity = arity.max(last)
        depth += 1
      }
      b'd' | b'o' | b'x' | b'X' | b'c' => {
        if last == 0 && depth < 0 {
          implicit = (implicit + 1).min(2)
        }
        depth -= 1
        last = 0
      }
      b's' | b'l' => {
        if last > 0 {
          depth -= 1
          text_mask = text_mask | (1 << (last - 1))
        }
        if depth < 0 {
          implicit = (implicit + 1).min(2)
        }
      }
      b'P' => i += 1
      b'g' => {
        depth += 1
        i += 1
      }
      b'\'' => {
        depth += 1
        i += 2
        last = 0
      }
      b'{' => {
        depth += 1
        while i + 1 < fmt.length() && fmt[i + 1] is (b'0'..<=b'9') {
          i += 1
        }
      }
      b'+'
      | b'-'
      | b'*'
      | b'/'
      | b'm'
      | b'A'
      | b'O'
      | b'&'
      | b'|'
      | b'^'
      | b'='
      | b'<'
      | b'>'
      | b'!'
      | b'~' as op => {
        if depth < 0 {
          implicit = (implicit + 1).min(2)
        }
        if op != b'!' && op != b'~' {
          depth -= 1
        }
        last = 0
      }
      _ => ()
    }
    i += 1
  }
  { arity: arity.max(implicit), text_mask, }
}

///|
/// Parse a C-style signed long. The base for the supplied value and the
/// decimal test used to consume a tput operand are distinct.
pub fn number(raw : String, auto_base~ : Bool) -> Int64? {
  let text = raw.trim_start(chars=" \t\n\r\u000b\u000c")
  let negative = text.has_prefix("-")
  let digits = if negative || text.has_prefix("+") { text[1:] } else { text }
  let (base, digits) = if auto_base &&
    (digits.has_prefix("0x") || digits.has_prefix("0X")) {
    (16, digits[2:])
  } else if auto_base && digits.has_prefix("0") {
    (8, digits)
  } else {
    (10, digits)
  }
  if digits.is_empty() {
    return None
  }
  let limit = if negative { 0x8000000000000000UL } else { 0x7fffffffffffffffUL }
  let mut magnitude = 0UL
  for ch in digits {
    let digit = match ch {
      '0'..<='9' => ch.to_int() - '0'.to_int()
      'a'..<='f' => ch.to_int() - 'a'.to_int() + 10
      'A'..<='F' => ch.to_int() - 'A'.to_int() + 10
      _ => return None
    }
    if digit >= base {
      return None
    }
    magnitude = if magnitude > (limit - digit.to_uint64()) / base.to_uint64() {
      limit
    } else {
      magnitude * base.to_uint64() + digit.to_uint64()
    }
  }
  Some(
    if negative {
      -magnitude.reinterpret_as_int64()
    } else {
      magnitude.reinterpret_as_int64()
    },
  )
}

///|
pub fn expand(
  fmt : Bytes,
  name : String,
  args : ArrayView[String],
) -> (Bytes, Int32, Int32) raise {
  let kind = signature(fmt, name)
  let mut provided = 0
  for arg in args {
    guard number(arg, auto_base=false) is Some(n) && n >= 0L else { break }
    provided += 1
  }
  let fixed_strings = match name {
    "Cs" | "Ms" | "pfkey" | "pfloc" | "pfx" | "pln" | "pfxl" => kind.text_mask
    _ => 0
  }
  // The pinned ncurses returns no expansion for extended string operands
  // outside its built-in string parameter signatures.
  if kind.text_mask != 0 && fixed_strings == 0 {
    return (b"", provided, kind.arity)
  }
  while provided < args.length() &&
        provided < kind.arity &&
        (fixed_strings & (1 << provided)) != 0 {
    provided += 1
  }
  let values = Array::make(9, 0)
  let strings = Array::make(9, b"")
  for i = 0; i < args.length().min(9); i = i + 1 {
    if (kind.text_mask & (1 << i)) != 0 {
      values[i] = i
      strings[i] = @utf8.encode(args[i])
    } else {
      values[i] = number(args[i], auto_base=true).unwrap_or(0L).to_int()
    }
  }
  (@terminfo.tparm(fmt, values, string_params=strings), provided, kind.arity)
}
