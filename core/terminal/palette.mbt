///|
/// Decode a GNU terminal palette component, stopping at an unescaped colon
/// or the end of the argument. Suffix selectors also stop at an equals sign.
pub fn palette_component(
  bytes : Bytes,
  start : Int32,
  stop_at_equals~ : Bool = false,
) -> (Bytes, Int32)? {
  guard start >= 0 && start <= bytes.length() else { return None }
  let mut index = start
  while index < bytes.length() {
    match bytes[index] {
      b':' => break
      b'=' if stop_at_equals => break
      b'\\' | b'^' =>
        return escaped_component(bytes, start, index, stop_at_equals)
      _ => index += 1
    }
  }
  Some((bytes[start:index].to_owned(), index))
}

///|
fn escaped_component(
  bytes : Bytes,
  start : Int32,
  first_escape : Int32,
  stop_at_equals : Bool,
) -> (Bytes, Int32)? {
  // Reserve a short suffix so one escape does not allocate for the entire palette.
  let out = @buffer.Buffer(capacity=first_escape - start + 16)
  out.write_bytesview(bytes[start:first_escape])
  let mut index = first_escape
  while index < bytes.length() {
    let byte = bytes[index]
    match byte {
      b':' => break
      b'=' if stop_at_equals => break
      b'\\' | b'^' => ()
      _ => {
        out.write_byte(byte)
        index += 1
        continue
      }
    }
    index += 1
    guard index < bytes.length() else { return None }
    let code = bytes[index]
    index += 1
    if byte == b'\\' {
      if code is (b'0'..<=b'7' | b'x' | b'X') {
        let base = if code is (b'x' | b'X') { 16 } else { 8 }
        let mut value = if base == 16 { 0 } else { code.to_int() - 48 }
        while index < bytes.length() {
          let digit = match bytes[index] {
            b'0'..<=b'9' as b => b.to_int() - 48
            b'a'..<=b'f' as b => b.to_int() - 87
            b'A'..<=b'F' as b => b.to_int() - 55
            _ => break
          }
          if digit >= base {
            break
          }
          value = (value * base + digit) & 255
          index += 1
        }
        out.write_byte(value.to_byte())
      } else {
        out.write_byte(
          match code {
            b'a' => 7
            b'b' => 8
            b'e' => 27
            b'f' => 12
            b'n' => 10
            b'r' => 13
            b't' => 9
            b'v' => 11
            b'?' => 127
            b'_' => b' '
            _ => code
          },
        )
      }
    } else if code == b'?' {
      out.write_byte(127)
      // GNU's caret escape emits DEL and leaves the question mark literal.
      out.write_byte(b'?')
    } else if code >= b'@' && code <= b'~' {
      out.write_byte((code.to_int() & 31).to_byte())
    } else {
      return None
    }
  }
  Some((out.to_bytes(), index))
}
