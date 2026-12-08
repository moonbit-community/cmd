///|
fn Field::empty() -> Field {
  { data: b""[:], width: 0, }
}

///|
fn Field::before(self : Field, other : Field) -> Field {
  if self.data.is_empty() {
    return other
  }
  if other.data.is_empty() {
    return self
  }
  let buffer = @buffer.Buffer(capacity=self.data.length() + other.data.length())
  buffer.write_bytesview(self.data)
  buffer.write_bytesview(other.data)
  { data: buffer.to_bytes()[:], width: self.width + other.width, }
}

///|
// Clip on character boundaries, retaining zero-cell combining marks after
// the final cell. Only a replacement character requires a copy.
fn Field::clip(
  self : Field,
  budget : Int32,
  profile : @textwidth.Profile,
) -> Field {
  let mut end = 0
  let mut width = 0
  let mut copied = 0
  let mut scratch : @buffer.Buffer? = None
  while end < self.data.length() {
    let byte = self.data[end]
    let (cells, size) = if byte >= b' ' && byte <= b'~' {
      (1, 1)
    } else {
      let (ch, size) = profile.next(self.data, end)
      (@textwidth.cells(ch, fallback=-1), size)
    }
    let used = if cells < 0 { 1 } else { cells }
    guard used <= budget - width else { break }
    if cells < 0 {
      guard profile == Utf8 else { return Field::empty() }
      let buffer = scratch.unwrap_or_else(() => @buffer.Buffer())
      buffer.write_bytesview(self.data[copied:end])
      buffer.write_bytesview(b"\xef\xbf\xbd")
      copied = end + size
      scratch = Some(buffer)
    }
    width += used
    end += size
  }
  let data = if scratch is Some(buffer) {
    buffer.write_bytesview(self.data[copied:end])
    buffer.to_bytes()[:]
  } else {
    self.data[:end]
  }
  { data, width, }
}

///|
fn hex_byte(byte : Byte) -> Bool {
  (byte >= b'0' && byte <= b'9') ||
  (byte >= b'a' && byte <= b'f') ||
  (byte >= b'A' && byte <= b'F')
}

///|
// util-linux advances its wrap cursor in decoded bytes, including tree art.
fn Field::wrap_advance(self : Field) -> Int32 {
  let mut end = self.data.length()
  for i = 0; i + 3 < self.data.length(); {
    if self.data[i] == b'\\' &&
      self.data[i + 1] == b'x' &&
      hex_byte(self.data[i + 2]) &&
      hex_byte(self.data[i + 3]) {
      end -= 3
      continue i + 4
    }
    continue i + 1
  }
  end
}
