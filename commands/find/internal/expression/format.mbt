///|
pub(all) enum FormatPart {
  Literal(Bytes)
  Flush
  Field(Char, Int32, Int32?, Bool, Bool, String)
}

///|
pub fn parse_format(format : String) -> Array[FormatPart] raise ParseError {
  let chars : Array[Char] = format.iter().collect()
  let parts = []
  let literal = @buffer.Buffer()
  let mut i = 0
  fn number() -> Int32 raise ParseError {
    let mut value = 0
    while i < chars.length() && chars[i] is ('0'..<='9') {
      let digit = chars[i].to_int() - 48
      guard value <= (0x7fffffff - digit) / 10 else {
        raise ParseError("format width or precision is too large")
      }
      value = value * 10 + digit
      i += 1
    }
    value
  }
  while i < chars.length() {
    let ch = chars[i]
    i += 1
    match ch {
      '\\' if i < chars.length() => {
        let c = chars[i]
        i += 1
        match c {
          'c' => {
            if !literal.is_empty() {
              parts.push(Literal(literal.to_bytes()))
            }
            parts.push(Flush)
            return parts
          }
          '0'..<='7' => {
            let mut value = c.to_int() - 48
            for _ in 0..<2 {
              if i >= chars.length() || !(chars[i] is ('0'..<='7')) {
                break
              }
              value = value * 8 + chars[i].to_int() - 48
              i += 1
            }
            literal.write_byte(value.to_byte())
          }
          'a' => literal.write_byte(b'\x07')
          'b' => literal.write_byte(b'\x08')
          'f' => literal.write_byte(b'\x0c')
          'n' => literal.write_byte(b'\n')
          'r' => literal.write_byte(b'\r')
          't' => literal.write_byte(b'\t')
          'v' => literal.write_byte(b'\x0b')
          '\\' => literal.write_byte(b'\\')
          _ => {
            literal.write_byte(b'\\')
            literal.write_char_utf8(c)
          }
        }
      }
      '%' if chars.get(i) == Some('%') => {
        literal.write_byte(b'%')
        i += 1
      }
      '%' => {
        if !literal.is_empty() {
          parts.push(Literal(literal.to_bytes()))
          literal.reset()
        }
        let mut left = false
        let mut zero = false
        let mut sign = ""
        while i < chars.length() && chars[i] is ('-' | '+' | ' ' | '#' | '0') {
          match chars[i] {
            '-' => left = true
            '0' => zero = true
            '+' => sign = "+"
            ' ' if sign == "" => sign = " "
            _ => ()
          }
          i += 1
        }
        let width = number()
        let precision = if chars.get(i) == Some('.') {
          i += 1
          Some(number())
        } else {
          None
        }
        guard chars.get(i) is Some(field) else {
          raise ParseError("error: % at end of format string")
        }
        guard field is ('d' | 'p' | 'P' | 'h' | 'H' | 'f' | 's' | 'y' | 'Y') else {
          raise ParseError("unsupported -printf directive: %\{field}")
        }
        parts.push(Field(field, width, precision, left, zero, sign))
        i += 1
      }
      _ => literal.write_char_utf8(ch)
    }
  }
  if !literal.is_empty() {
    parts.push(Literal(literal.to_bytes()))
  }
  parts
}
