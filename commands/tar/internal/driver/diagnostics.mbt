///|
fn looks_like_pattern(name : Bytes) -> Bool {
  for i = 0; i < name.length(); {
    match name[i] {
      b'*' | b'?' | b'[' => return true
      b'\\' => continue i + 2
      _ => continue i + 1
    }
  }
  false
}

///|
fn quote_name(name : Bytes, colon~ : Bool = false) -> String {
  let profile = @textwidth.current()
  let out = StringBuilder()
  for i = 0; i < name.length(); {
    let byte = name[i]
    if profile == Utf8 && byte >= 128 {
      let (scalar, length) = profile.next(name, i)
      if scalar is Some(char) && !char.is_control() {
        out.write_char(char)
        continue i + length
      }
    }
    match byte {
      7 => out.write_string("\\a")
      8 => out.write_string("\\b")
      9 => out.write_string("\\t")
      10 => out.write_string("\\n")
      11 => out.write_string("\\v")
      12 => out.write_string("\\f")
      13 => out.write_string("\\r")
      b'\\' => out.write_string("\\\\")
      b':' if colon => out.write_string("\\:")
      b' '..<=b'~' => out.write_char(byte.to_int().unsafe_to_char())
      _ => {
        let n = byte.to_int()
        out.write_char('\\')
        for digit in [n >> 6, (n >> 3) & 7, n & 7] {
          out.write_char((48 + digit).unsafe_to_char())
        }
      }
    }
    continue i + 1
  }
  out.to_string()
}
