///|
priv suberror FormatEnd {
  Stop
  Invalid(String)
}

///|
fn hex_val(c : Char) -> Int32 {
  match c {
    '0'..<='9' => c.to_int() - 0x30
    'a'..<='f' => c.to_int() - 0x61 + 10
    'A'..<='F' => c.to_int() - 0x41 + 10
    _ => -1
  }
}

///|
fn push_char_utf8(out : Array[Byte], c : Char) -> Unit {
  if c.to_int() < 0x80 {
    out.push(c.to_int().to_byte())
  } else {
    for b in @utf8.encode(c.to_string()) {
      out.push(b)
    }
  }
}

///|
fn push_string_utf8(out : Array[Byte], s : String) -> Unit {
  for b in @utf8.encode(s) {
    out.push(b)
  }
}

///|
/// Write the escape at `start` and return the number of characters consumed.
fn emit_escape(
  out : Array[Byte],
  chars : Array[Char],
  start : Int32,
  in_b~ : Bool = false,
) -> Int32 raise FormatEnd {
  if start + 1 >= chars.length() {
    out.push(b'\\')
    return 1
  }
  let e = chars[start + 1]
  let simple : Int32 = match e {
    'a' => 0x07
    'b' => 0x08
    'e' => 0x1B
    'f' => 0x0C
    'n' => 0x0A
    'r' => 0x0D
    't' => 0x09
    'v' => 0x0B
    '\\' => 0x5C
    '"' => 0x22
    '\'' => 0x27
    _ => -1
  }
  if simple >= 0 {
    out.push(simple.to_byte())
    return 2
  }
  if e == 'c' {
    raise Stop
  }
  if e is ('0'..<='7') {
    // FORMAT strings take up to three octal digits total (`\101`, and `\010`
    // leaves a following digit alone). In %b arguments a leading `0` is a
    // marker followed by up to three more digits (`\0102` is one byte), while
    // `\101` still works, matching GNU printf.
    let mut i = start + 1
    if in_b && e == '0' {
      i += 1
    }
    let mut value = 0
    let mut count = 0
    while i < chars.length() && count < 3 && chars[i] is ('0'..<='7') {
      value = value * 8 + (chars[i].to_int() - 0x30)
      i += 1
      count += 1
    }
    out.push((value % 256).to_byte())
    return i - start
  }
  if e == 'x' {
    let mut i = start + 2
    let mut value = 0
    let mut count = 0
    while i < chars.length() && count < 2 && hex_val(chars[i]) >= 0 {
      value = value * 16 + hex_val(chars[i])
      i += 1
      count += 1
    }
    if count == 0 {
      raise Invalid("printf: missing hexadecimal number in escape")
    }
    out.push(value.to_byte())
    return 2 + count
  }
  if e == 'u' || e == 'U' {
    let need = if e == 'u' { 4 } else { 8 }
    let mut value = 0
    for k in 0..<need {
      let idx = start + 2 + k
      if idx >= chars.length() || hex_val(chars[idx]) < 0 {
        raise Invalid("printf: missing hexadecimal number in escape")
      }
      value = value * 16 + hex_val(chars[idx])
    }
    if value >= 0xD800 && value <= 0xDFFF {
      raise Invalid("printf: invalid universal character name \\\{e}")
    }
    match value.to_char() {
      Some(c) => push_char_utf8(out, c)
      None =>
        // Complete out-of-range names pass through literally.
        for k in start..<(start + 2 + need) {
          push_char_utf8(out, chars[k])
        }
    }
    2 + need
  } else {
    out.push(b'\\')
    push_char_utf8(out, e)
    2
  }
}

///|
/// Left-pad `body` with zeros to at least `prec` digits; precision 0 renders
/// the value 0 as an empty string, matching C printf.
fn apply_precision(body : String, prec : Int32?) -> String {
  match prec {
    Some(p) => {
      if body == "0" && p == 0 {
        return ""
      }
      if body.length() >= p {
        body
      } else {
        "0".repeat(p - body.length()) + body
      }
    }
    None => body
  }
}

///|
/// Assemble sign/prefix + body into a field of `width` characters. With the
/// zero flag, padding zeros go between the prefix and the body.
fn pad_field(
  prefix : String,
  body : String,
  width : Int32?,
  minus : Bool,
  zero : Bool,
) -> String {
  let content = prefix + body
  match width {
    Some(w) =>
      if content.length() >= w {
        content
      } else if minus {
        content + " ".repeat(w - content.length())
      } else if zero {
        prefix + "0".repeat(w - content.length()) + body
      } else {
        " ".repeat(w - content.length()) + content
      }
    None => content
  }
}

///|
/// Append raw bytes into `out`, space-padded to `width` bytes.
fn emit_padded_bytes(
  out : Array[Byte],
  bytes : BytesView,
  width : Int32?,
  minus : Bool,
) -> Unit {
  let pad = match width {
    Some(w) => if w > bytes.length() { w - bytes.length() } else { 0 }
    None => 0
  }
  if pad > 0 && !minus {
    for _ in 0..<pad {
      out.push(b' ')
    }
  }
  for byte in bytes {
    out.push(byte)
  }
  if pad > 0 && minus {
    for _ in 0..<pad {
      out.push(b' ')
    }
  }
}

///|
fn shell_quote(text : String) -> String {
  @quoting.shell_escape(@utf8.encode(text)[:])
}
