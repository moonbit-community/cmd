///|
pub(all) enum TimeFormat {
  Ctime
  Epoch
  Calendar(String, fraction~ : Bool)
  ZoneName
  LiteralBytes(Bytes)
}

///|
fn TimeFormat::from_selector(code : Byte) -> TimeFormat {
  match code {
    b'@' => Epoch
    b'+' => Calendar("%Y-%m-%d+%T", fraction=true)
    b'Z' => ZoneName
    _ if b"%aAbBcCdDeFgGhHIjklmMnpPrRsStTuUVwWxXyYz"
      .iter()
      .any(ch => ch == code) =>
      Calendar(
        "%" + code.to_int().unsafe_to_char().to_string(),
        fraction=code is (b'S' | b'T' | b'X'),
      )
    _ => LiteralBytes(Bytes::from_array([b'%', code]))
  }
}

///|
pub(all) enum FormatField {
  PathPart(Char)
  Depth
  Kind(Bool)
  LinkTarget
  Inode
  Device
  Filesystem
  Size
  Timestamp(@fsops.TimestampKind, TimeFormat)
  BirthTime(epoch~ : Bool)
  SecurityContext
}

///|
pub(all) enum FormatPart {
  Literal(Bytes)
  Flush
  Field(
    FormatField,
    width~ : Int32,
    precision~ : Int32?,
    left~ : Bool,
    zero~ : Bool,
    sign~ : String,
  )
}

///|
fn format_escape(source : Bytes, start : Int32) -> (Byte, Int32)? {
  let value = match source[start] {
    b'0'..<=b'7' => {
      let mut value = source[start].to_int() - 48
      let mut end = start + 1
      while end < source.length() &&
            end < start + 3 &&
            source[end] is (b'0'..<=b'7') {
        value = value * 8 + source[end].to_int() - 48
        end += 1
      }
      return Some((value.to_byte(), end))
    }
    b'a' => b'\x07'
    b'b' => b'\x08'
    b'f' => b'\x0c'
    b'n' => b'\n'
    b'r' => b'\r'
    b't' => b'\t'
    b'v' => b'\x0b'
    b'\\' => b'\\'
    _ => return None
  }
  Some((value, start + 1))
}

///|
// GNU overwrites the backslash in the diagnostic argument with the decoded
// byte and leaves the following bytes in place. A decoded NUL ends the label.
fn format_label(format : String) -> String {
  let source = @utf8.encode(format)
  let label = @buffer.Buffer()
  let mut i = 0
  while i < source.length() {
    let ch = source[i]
    i += 1
    if ch == b'\\' &&
      i < source.length() &&
      format_escape(source, i) is Some((value, end)) {
      if value == 0 {
        break
      }
      label.write_byte(value)
      label.write_bytesview(source[i:end])
      i = end
    } else {
      label.write_byte(ch)
    }
  }
  @utf8.decode_lossy(label.to_bytes())
}

///|
async fn Parser::parse_format(
  self : Parser,
  format : String,
) -> Array[FormatPart] {
  let source = @utf8.encode(format)
  let parts = []
  let literal = @buffer.Buffer()
  let mut i = 0
  fn flush_literal() -> Unit {
    if !literal.is_empty() {
      parts.push(Literal(literal.to_bytes()))
      literal.reset()
    }
  }
  fn number() -> Int32 raise ParseError {
    let mut value = 0
    while i < source.length() && source[i] is (b'0'..<=b'9') {
      let digit = source[i].to_int() - 48
      guard value <= (0x7fffffff - digit) / 10 else {
        raise ParseError("format width or precision is too large")
      }
      value = value * 10 + digit
      i += 1
    }
    value
  }
  while i < source.length() {
    let start = i
    let ch = source[i]
    i += 1
    match ch {
      b'\\' => {
        guard i < source.length() else {
          (self.warn)(b"escape `\\' followed by nothing at all")
          literal.write_byte(ch)
          break
        }
        let c = source[i]
        if c == b'c' {
          flush_literal()
          parts.push(Flush)
          return parts
        }
        if format_escape(source, i) is Some((value, end)) {
          literal.write_byte(value)
          i = end
        } else {
          i += 1
          (self.warn)(b"unrecognized escape `\\" + Bytes::make(1, c) + b"'")
          literal.write_bytesview(source[start:i])
        }
      }
      b'%' => {
        guard i < source.length() else {
          raise ParseError("error: % at end of format string")
        }
        let mut left = false
        let mut sign = ""
        while i < source.length() && source[i] is (b'-' | b'+' | b' ' | b'#') {
          match source[i] {
            b'-' => left = true
            b'+' => sign = "+"
            b' ' if sign == "" => sign = " "
            _ => ()
          }
          i += 1
        }
        let zero = i < source.length() && source[i] == b'0'
        let width = number()
        let precision = if i < source.length() && source[i] == b'.' {
          i += 1
          Some(number())
        } else {
          None
        }
        // The GNU reserved-directive diagnostic includes the terminating NUL
        // when a flag, width or precision ends the format.
        let code = if i < source.length() { source[i] } else { b'\x00' }
        let name = code.to_int().unsafe_to_char()
        i += 1
        let field : FormatField = match code {
          b'%' => {
            literal.write_bytesview(source[start:i - 1])
            continue
          }
          b'd' => Depth
          b'y' | b'Y' => Kind(code == b'Y')
          b'l' => LinkTarget
          b'i' | b'D' | b'F' => {
            require_procfs("%\{name}")
            match code {
              b'i' => Inode
              b'D' => Device
              _ => Filesystem
            }
          }
          b's' => Size
          b'Z' => SecurityContext
          b'p' | b'P' | b'h' | b'H' | b'f' => PathPart(name)
          b'a' | b'c' | b't' | b'A' | b'B' | b'C' | b'T' => {
            let time_format : TimeFormat = if code
              is (b'A' | b'B' | b'C' | b'T') {
              guard i < source.length() else {
                (self.warn)(
                  @utf8.encode(
                    "format directive `%\{name}' should be followed by another character",
                  ),
                )
                literal.write_bytesview(source[start:i])
                continue
              }
              let byte = source[i]
              i += 1
              TimeFormat::from_selector(byte)
            } else {
              Ctime
            }
            match code {
              b'a' | b'A' => Timestamp(AccessTime, time_format)
              b'c' | b'C' => Timestamp(StatusChangeTime, time_format)
              b'B' => BirthTime(epoch=time_format is Epoch)
              _ => Timestamp(ModificationTime, time_format)
            }
          }
          b'\x00' | b'{' | b'[' | b'(' =>
            raise ParseError(
              "error: the format directive `%\{name}' is reserved for future use",
            )
          b'b' | b'g' | b'G' | b'k' | b'm' | b'M' | b'n' | b'S' | b'u' | b'U' =>
            raise ParseError("unsupported -printf directive: %\{name}")
          _ => {
            (self.warn)(
              b"unrecognized format directive `%" + Bytes::make(1, code) + b"'",
            )
            literal.write_bytesview(source[start:i])
            continue
          }
        }
        flush_literal()
        parts.push(Field(field, width~, precision~, left~, zero~, sign~))
      }
      _ => literal.write_byte(ch)
    }
  }
  flush_literal()
  parts
}
