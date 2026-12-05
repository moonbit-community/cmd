///|
priv enum ResponseLength {
  Missing
  Unknown
  Known(Int64)
}

///|
fn ResponseLength::value(self : ResponseLength) -> Int64? {
  if self is Known(n) {
    Some(n)
  } else {
    None
  }
}

///|
// Wget reads the decimal prefix of the first length field through its
// 512-byte header buffer. A missing numeric prefix converts to zero.
fn response_length(bytes : Bytes) -> ResponseLength {
  let end = bytes.length().min(511)
  let mut pos = 0
  while pos < end && bytes[pos] is (b' ' | 9..<=13) {
    pos += 1
  }
  let negative = pos < end && bytes[pos] == b'-'
  if pos < end && bytes[pos] is (b'+' | b'-') {
    pos += 1
  }
  let mut n = 0L
  while pos < end && bytes[pos] is (b'0'..<=b'9') {
    let digit = (bytes[pos].to_int() - 48).to_int64()
    if n > (9223372036854775807L - digit) / 10L {
      return Unknown
    }
    n = n * 10L + digit
    pos += 1
  }
  if negative && n != 0L {
    Unknown
  } else {
    Known(n)
  }
}

///|
priv struct HeaderBlock {
  mut pending : Bytes?
  mut truncated : Bool
  mut length : ResponseLength
}

///|
fn HeaderBlock::receive(
  self : HeaderBlock,
  event : @netops.ResponseLine,
  ignore_length : Bool,
) -> HttpHeader? {
  if event is Status(_, _) {
    self.truncated = false
    self.pending = None
    self.length = if ignore_length { Unknown } else { Missing }
    return None
  }
  let bytes = match event {
    Field(bytes) => {
      if self.truncated {
        return None
      }
      match bytes.to_array().search(b'\x00') {
        Some(end) => {
          self.truncated = true
          bytes[:end].to_owned()
        }
        None => bytes
      }
    }
    _ => b""
  }
  if bytes.length() > 0 && (bytes[0] == b' ' || bytes[0] == b'\t') {
    if self.pending is Some(previous) {
      let joined = Buffer()
      for byte in previous {
        joined.write_byte(
          if byte == b'\r' || byte == b'\n' {
            b' '
          } else {
            byte
          },
        )
      }
      joined.write_bytesview(bytes)
      self.pending = Some(joined.to_bytes())
    }
    return None
  }
  let admitted = self.pending
  self.pending = if event is Field(_) { Some(bytes) } else { None }
  match admitted {
    Some(raw) => {
      let field = @netops.parse_header_line(
        cookie_bytes(
          cookie_text(raw).trim_end(chars=" \t\r\n\u000b\u000c").to_owned(),
        ),
      )
      if self.length is Missing &&
        field is Some(header) &&
        header.name.to_lower() == "content-length" {
        self.length = response_length(header.bytes())
      }
      field
    }
    None => None
  }
}
