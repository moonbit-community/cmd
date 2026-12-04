///|
/// Stream format errors and unsupported compression levels. I/O errors
/// propagate from the supplied reader or writer.
pub suberror GzipError {
  GzipError(String)
}

///|
async fn gzip_header(bits : Bits, first : Byte, second : Byte) -> Unit {
  let header = FixedArray::make(12, b'\x00')
  header[0] = first
  header[1] = second
  for index in 2..<10 {
    header[index] = bits.take(8).to_byte()
  }
  guard header[2] == b'\x08' else {
    raise GzipError("unsupported compression method")
  }
  let flags = header[3].to_int()
  guard (flags & 0xe0) == 0 else {
    raise GzipError("reserved gzip header flags")
  }
  guard (flags & 0x1e) != 0 else { return }
  let (prefix_length, extra_length) = if (flags & 4) != 0 {
    header[10] = bits.take(8).to_byte()
    header[11] = bits.take(8).to_byte()
    (12, header[10].to_int() | (header[11].to_int() << 8))
  } else {
    (10, 0)
  }
  let verify_crc = (flags & 2) != 0
  let mut crc = if verify_crc {
    @crc32.hash(header.unsafe_reinterpret_as_bytes()[:prefix_length])
  } else {
    0U
  }
  for remaining = extra_length; remaining > 0; {
    let chunk = bits.header_chunk()
    let len = remaining.min(chunk.length())
    if verify_crc {
      crc = @crc32.update(crc, chunk[:len])
    }
    bits.position += len
    continue remaining - len
  }
  for bit in [8, 16] {
    guard (flags & bit) != 0 else { continue }
    for ;; {
      let chunk = bits.header_chunk()
      let end = chunk.find(b"\x00")
      let len = match end {
        Some(index) => index + 1
        None => chunk.length()
      }
      if verify_crc {
        crc = @crc32.update(crc, chunk[:len])
      }
      bits.position += len
      if end is Some(_) {
        break
      }
    }
  }
  if verify_crc && (crc & 0xffffU) != bits.take(16).reinterpret_as_uint() {
    raise GzipError("header checksum mismatch")
  }
}

///|
// Reading the fixed header exhausts all DEFLATE lookahead. Optional fields
// can then borrow contiguous bytes up to the next refill.
async fn Bits::header_chunk(self : Bits) -> BytesView {
  guard self.refill() else { raise GzipError("unexpected end of file") }
  self.buffer.unsafe_reinterpret_as_bytes()[self.position:self.end]
}

///|
/// Decode concatenated gzip members with bounded input, history and output
/// buffers. Returns true for trailing garbage. A late format/read error keeps
/// the decoded prefix already written; `test_only` validates without output.
pub async fn decode_reader(
  input : &@io.BinaryReader,
  output : &@io.BinaryWriter,
  test_only : Bool,
) -> Bool {
  let bits = Bits::new(input)
  let mut members = 0
  while bits.next_byte() is Some(first) {
    if members > 0 && first == b'\x00' {
      while bits.next_byte() is Some(byte) {
        if byte != b'\x00' {
          return true
        }
      }
      return false
    }
    guard bits.next_byte() is Some(second) else {
      raise GzipError(
        if first == b'\x00' {
          "not in gzip format"
        } else {
          "unexpected end of file"
        },
      )
    }
    guard first == b'\x1f' && second is (b'\x8b' | b'\x9e') else {
      if members > 0 {
        return true
      }
      raise GzipError("not in gzip format")
    }
    gzip_header(bits, first, second)
    let (checksum, size) = inflate(bits, output, test_only)
    let expected_crc = bits.uint32_le()
    let expected_size = bits.uint32_le()
    guard expected_crc == checksum else {
      let message = "invalid compressed data--crc error"
      raise GzipError(
        if expected_size == size {
          message
        } else {
          message + "\ninvalid compressed data--length error"
        },
      )
    }
    guard expected_size == size else {
      raise GzipError("invalid compressed data--length error")
    }
    members += 1
  }
  guard members > 0 else { raise GzipError("unexpected end of file") }
  false
}

///|
/// Write one gzip member. The optional original name is stored as raw bytes.
/// The timestamp is in Unix seconds, with zero indicating an omitted time.
pub async fn encode(
  input : &@io.BinaryReader,
  output : &@io.BinaryWriter,
  level~ : Int32 = 6,
  original_name? : Bytes,
  mtime~ : UInt32 = 0U,
  os_code~ : Byte = b'\xff',
) -> Unit {
  guard level >= 1 && level <= 9 else {
    raise GzipError("compression level must be between 1 and 9")
  }
  let extra = if level == 1 {
    b'\x04'
  } else if level == 9 {
    b'\x02'
  } else {
    b'\x00'
  }
  if original_name is Some(name) && name[:].find(b"\x00") is Some(_) {
    raise GzipError("gzip member name contains a NUL byte")
  }
  let header = FixedArray::make(10, b'\x00')
  header[0] = b'\x1f'
  header[1] = b'\x8b'
  header[2] = b'\x08'
  if original_name is Some(_) {
    header[3] = b'\x08'
  }
  header.unsafe_write_uint32_le(4, mtime)
  header[8] = extra
  header[9] = os_code
  output.write(header.unsafe_reinterpret_as_bytes())
  if original_name is Some(name) {
    output.write(name)
    output.write(b"\x00")
  }
  let encoder = @flate.IncrementalEncoder(level~)
  let input_buf = FixedArray::make(65536, b'\x00')
  let output_buf = FixedArray::make(65536, b'\x00')
  let mut crc = 0U
  let mut size = 0U
  for ;; {
    let n = input.read_into(input_buf.mut_view())
    let bytes = input_buf.unsafe_reinterpret_as_bytes()[:n]
    crc = @crc32.update(crc, bytes)
    size += n.reinterpret_as_uint()
    let action : @flate.DeflateAction = if n == 0 { Finish } else { Continue }
    for offset = 0 {
      let step = encoder.step(bytes[offset:], output_buf.mut_view(), action~)
      if step.produced > 0 {
        output.write(output_buf.unsafe_reinterpret_as_bytes()[:step.produced])
      }
      match step.status {
        NeedMoreOutput => continue offset + step.consumed
        NeedMoreInput | Done => break
      }
    }
    if n == 0 {
      break
    }
  }
  output_buf.unsafe_write_uint32_le(0, crc)
  output_buf.unsafe_write_uint32_le(4, size)
  output.write(output_buf.unsafe_reinterpret_as_bytes()[:8])
}
