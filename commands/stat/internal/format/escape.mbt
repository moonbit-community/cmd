///|
fn parse_escape(format : String, start : Int32, fields : Array[Field]) -> Int32 {
  if start == format.length() {
    fields.push(Warning("backslash at end of format"))
    fields.push(ByteValue(b'\\'))
    return start
  }
  let escape = format[start]
  let hex = escape == 'x'
  if hex || escape is ('0'..<='7') {
    let base = if hex { 16 } else { 8 }
    let first = if hex { start + 1 } else { start }
    let mut i = first
    let mut value = 0
    while i < format.length() && i - first < (if hex { 2 } else { 3 }) {
      let digit = match format[i] {
        '0'..<='9' as c => c.to_int() - 48
        'a'..<='f' as c => c.to_int() - 87
        'A'..<='F' as c => c.to_int() - 55
        _ => break
      }
      if digit >= base {
        break
      }
      value = value * base + digit
      i += 1
    }
    if i != first {
      fields.push(ByteValue(value.to_byte()))
      return i
    }
  }
  let value = match escape {
    'a' => 7
    'b' => 8
    'e' => 27
    'f' => 12
    'n' => 10
    'r' => 13
    't' => 9
    'v' => 11
    '"' | '\\' => escape.to_int()
    _ => {
      let character = format.get_char(start).unwrap()
      fields.push(
        Warning("unrecognized escape '\\" + character.to_string() + "'"),
      )
      fields.push(Literal(character.to_string()))
      return start + character.to_string().length()
    }
  }
  fields.push(ByteValue(value.to_byte()))
  start + 1
}
