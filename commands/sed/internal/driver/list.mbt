///|
fn list_width(parsed : @args.ParsedArgs) -> Int32 {
  fn decimal(value : String) -> Int32 {
    let text = value.trim_start(chars=" \t\n\r\u000b\u000c")
    let mut end = if text.has_prefix("+") || text.has_prefix("-") {
      1
    } else {
      0
    }
    while end < text.length() && text[end] is ('0'..<='9') {
      end += 1
    }
    // sed reads a signed decimal prefix. An empty prefix or a value outside
    // the host long range does not select a positive wrapping width.
    (@string.parse_int64(text[:end], radix=10) catch { _ => 0L }).to_int()
  }
  if parsed.last_value("line-length") is Some(value) {
    return decimal(value)
  }
  if @env.get_env_var("COLS") is Some(value) {
    let columns = decimal(value)
    if columns > 1 {
      return columns - 1
    }
  }
  70
}

///|
async fn Runtime::list(self : Runtime, space : Space, width : Int32) -> Unit {
  let bytes = match space.data {
    Some(bytes) => bytes
    None => @bytere.bytes(space.text())[:]
  }
  let out = Buffer(capacity=bytes.length().min(8192))
  if self.missing_newline {
    out.write_byte(self.delimiter)
  }
  let octal = b"01234567"
  let mut column = 0
  for byte in bytes {
    let escape = match byte {
      b'\\' => Some(b'\\')
      b'\x07' => Some(b'a')
      b'\x08' => Some(b'b')
      b'\x0c' => Some(b'f')
      b'\n' => Some(b'n')
      b'\r' => Some(b'r')
      b'\t' => Some(b't')
      b'\x0b' => Some(b'v')
      _ => None
    }
    let count = if escape is Some(_) {
      2
    } else if byte >= b' ' && byte <= b'~' {
      1
    } else {
      4
    }
    if width > 0 {
      if column >= width - count {
        out.write_byte(b'\\')
        out.write_byte(self.delimiter)
        column = 0
      }
      column += count
    }
    match escape {
      Some(c) => {
        out.write_byte(b'\\')
        out.write_byte(c)
      }
      None if count == 1 => out.write_byte(byte)
      None => {
        let n = byte.to_int()
        out.write_byte(b'\\')
        out.write_byte(octal[n >> 6])
        out.write_byte(octal[(n >> 3) & 7])
        out.write_byte(octal[n & 7])
      }
    }
    if out.length() >= 8192 {
      self.output.write_bytes(out.to_bytes())
      out.reset()
    }
  }
  out.write_byte(b'$')
  out.write_byte(self.delimiter)
  self.output.write_bytes(out.to_bytes())
  self.missing_newline = false
}
