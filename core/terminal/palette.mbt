///|
/// Decode a GNU terminal palette component, stopping at an unescaped colon
/// or the end of the argument. Suffix selectors also stop at an equals sign.
pub fn palette_component(
  bytes : Bytes,
  start : Int32,
  stop_at_equals~ : Bool = false,
) -> (Bytes, Int32)? {
  let out : Array[Byte] = []
  let mut index = start
  while index < bytes.length() &&
        bytes[index] != b':' &&
        !(stop_at_equals && bytes[index] == b'=') {
    let byte = bytes[index]
    index += 1
    if byte == b'\\' {
      guard index < bytes.length() else { return None }
      let code = bytes[index]
      index += 1
      if code is (b'0'..<=b'7' | b'x' | b'X') {
        let base = if code is (b'x' | b'X') { 16 } else { 8 }
        let mut value = if base == 16 { 0 } else { code.to_int() - 48 }
        while index < bytes.length() {
          let digit = match bytes[index] {
            b'0'..<=b'9' as b => b.to_int() - 48
            b'a'..<=b'f' as b => b.to_int() - 87
            b'A'..<=b'F' as b => b.to_int() - 55
            _ => -1
          }
          if digit < 0 || digit >= base {
            break
          }
          value = (value * base + digit) % 256
          index += 1
        }
        out.push(value.to_byte())
      } else {
        out.push(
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
    } else if byte == b'^' {
      guard index < bytes.length() else { return None }
      let code = bytes[index]
      index += 1
      if code == b'?' {
        out.push(127)
        // GNU's caret escape emits DEL and leaves the question mark literal.
        out.push(b'?')
      } else if code >= b'@' && code <= b'~' {
        out.push((code.to_int() & 31).to_byte())
      } else {
        return None
      }
    } else {
      out.push(byte)
    }
  }
  Some((Bytes::from_array(out), index))
}
