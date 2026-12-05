///|
async fn Bits::copy_unrecognized(
  self : Bits,
  first : Byte,
  second : Byte?,
  output : &@io.BinaryWriter,
  test_only : Bool,
  first_member~ : Bool,
) -> Int64 {
  let prefix = @buffer.Buffer()
  prefix.write_byte(first)
  if second is Some(byte) {
    prefix.write_byte(byte)
    if first == b'\x1f' {
      let format = match byte {
        b'\x1e' => Some("pack")
        b'\x9d' => Some("compress")
        b'\xa0' => Some("LZH")
        _ => None
      }
      if format is Some(format) {
        raise GzipError("unsupported " + format + " input")
      }
    } else if first_member &&
      first == b'P' &&
      byte == b'K' &&
      self.next_byte() is Some(third) {
      prefix.write_byte(third)
      if third == b'\x03' && self.next_byte() is Some(fourth) {
        prefix.write_byte(fourth)
        if fourth == b'\x04' {
          raise GzipError("unsupported ZIP input")
        }
      }
    }
  }
  // A previous DEFLATE member can leave complete bytes in the bit cursor.
  while self.available >= 8 {
    prefix.write_byte(self.take(8).to_byte())
  }
  let mut size = prefix.length().to_int64()
  if !test_only {
    output.write(prefix.to_bytes())
  }
  while self.refill() {
    let chunk = self.buffer.unsafe_reinterpret_as_bytes()[self.position:self.end]
    if !test_only {
      output.write(chunk)
    }
    size += chunk.length().to_int64()
    self.position = self.end
  }
  size
}
