///|
#derive(Eq)
pub(all) enum HexFormat {
  IntelHex
  SRecord
}

///|
priv suberror InvalidRecord {
  InvalidRecord(String)
}

///|
fn nibble(byte : Byte) -> Int32 {
  match byte {
    b'0'..<=b'9' => byte.to_int() - 48
    b'A'..<=b'F' => byte.to_int() - 55
    b'a'..<=b'f' => byte.to_int() - 87
    _ => -1
  }
}

///|
fn hex_format(header : Bytes) -> HexFormat? {
  if header.length() >= 9 &&
    header[0] == b':' &&
    header[1:9].iter().all(byte => nibble(byte) >= 0) &&
    header[7] == b'0' &&
    header[8] is (b'0'..<=b'5') {
    Some(IntelHex)
  } else if header.has_prefix(b"$$") ||
    (header[0] == b'S' && header[1:4].iter().all(byte => nibble(byte) >= 0)) {
    Some(SRecord)
  } else {
    None
  }
}

///|
priv struct RecordReader {
  view : @fs.FileView
  format : HexFormat
  mut pos : Int64
  mut line : Int64
  mut segment : Int64
  mut linear : Int64
}

///|
fn RecordReader::new(
  file : @fs.File,
  format : HexFormat,
  offset : Int64,
) -> RecordReader {
  {
    view: file.at(offset),
    format,
    pos: offset,
    line: 1L,
    segment: 0L,
    linear: 0L,
  }
}

///|
fn RecordReader::bad_byte(r : RecordReader, byte : Byte) -> InvalidRecord {
  let name = if r.format is IntelHex { "Intel Hex" } else { "S-record" }
  let display = if byte >= 32 && byte < 127 {
    byte.to_int().unsafe_to_char().to_string()
  } else {
    "\\" + byte.to_int().to_string(radix=8).pad_start(3, '0')
  }
  InvalidRecord("\{r.line}: unexpected character `\{display}' in \{name} file")
}

///|
async fn RecordReader::take(r : RecordReader, count : Int32) -> Bytes {
  let bytes = r.view.read_exactly(count)
  r.pos += count.to_int64()
  bytes
}

///|
async fn RecordReader::hex(r : RecordReader, count : Int32) -> Bytes {
  let text = r.take(count * 2)
  let out = FixedArray::make(count, b'\x00')
  for i in 0..<count {
    let high = nibble(text[2 * i])
    let low = nibble(text[2 * i + 1])
    if high < 0 {
      raise r.bad_byte(text[2 * i])
    }
    if low < 0 {
      raise r.bad_byte(text[2 * i + 1])
    }
    out[i] = ((high << 4) | low).to_byte()
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
priv enum Record {
  Payload(Int64, Int64, BytesView)
  Boundary
  End
}

///|
async fn RecordReader::intel(r : RecordReader, offset : Int64) -> Record {
  let head = r.hex(4)
  let length = head[0].to_int()
  let address = head.unsafe_read_uint16_be(1).to_int64()
  let kind = head[3].to_int()
  let tail = r.hex(length + 1)
  let mut sum = 0
  for byte in head {
    sum += byte.to_int()
  }
  for byte in tail[:length] {
    sum += byte.to_int()
  }
  let check = -sum & 255
  if check != tail[length].to_int() {
    raise InvalidRecord(
      "\{r.line}: bad checksum in Intel Hex file (expected \{check}, found \{tail[length].to_int()})",
    )
  }
  match kind {
    0 => Payload(offset, r.segment + r.linear + address, tail[:length])
    1 => End
    2 | 3 | 4 | 5 => {
      let valid = match kind {
        2 | 4 => length == 2
        3 => length == 4
        _ => length == 2 || length == 4
      }
      if !valid {
        let what = match kind {
          2 => "extended address record"
          3 => "extended start address"
          4 => "extended linear address record"
          _ => "extended linear start address"
        }
        raise InvalidRecord("\{r.line}: bad \{what} length in Intel Hex file")
      }
      if kind == 2 {
        r.segment = tail.unsafe_read_uint16_be(0).to_int64() << 4
      }
      if kind == 4 {
        r.linear = tail.unsafe_read_uint16_be(0).to_int64() << 16
      }
      Boundary
    }
    _ =>
      raise InvalidRecord(
        "\{r.line}: unrecognized ihex type \{kind} in Intel Hex file",
      )
  }
}

///|
async fn RecordReader::motorola(r : RecordReader, offset : Int64) -> Record {
  let kind = r.take(1)[0]
  let count = r.hex(1)[0].to_int()
  let width = match kind {
    b'2' | b'8' => 3
    b'3' | b'7' => 4
    _ => 2
  }
  if count < width + 1 {
    raise InvalidRecord("\{r.line}: byte count \{count} too small")
  }
  if !(kind is (b'1'..<=b'3' | b'7'..<=b'9')) {
    ignore(r.take(count * 2))
    return Boundary
  }
  let bytes = r.hex(count)
  let start_record = kind >= b'7'
  let end = if start_record { width } else { count - 1 }
  let mut sum = count
  for byte in bytes[:end] {
    sum += byte.to_int()
  }
  if 255 - (sum & 255) != bytes[end].to_int() {
    raise InvalidRecord("\{r.line}: bad checksum in S-record file")
  }
  if start_record {
    return End
  }
  let mut address = 0L
  for byte in bytes[:width] {
    address = (address << 8) | byte.to_int64()
  }
  Payload(offset, address, bytes[width:end])
}

///|
async fn RecordReader::next(r : RecordReader) -> Record {
  while r.view.peek() is Some(chunk) {
    let first = chunk[0]
    if first is (b'\r' | b'\n') {
      let mut n = 0
      while n < chunk.length() && chunk[n] is (b'\r' | b'\n') {
        if chunk[n] == b'\n' {
          r.line += 1
        }
        n += 1
      }
      r.view.drop_exactly(n)
      r.pos += n.to_int64()
      continue
    }
    let start = r.pos
    if r.format is SRecord && first is (b'$' | b' ') {
      if r.view.read_until(b"\n", include_delimiter=true) is Some(line) {
        r.pos += line.length().to_int64()
        r.line += 1
      }
      return Boundary
    }
    r.view.drop_exactly(1)
    r.pos += 1
    match (r.format, first) {
      (IntelHex, b':') => return r.intel(start)
      (SRecord, b'S') => return r.motorola(start)
      _ => raise r.bad_byte(first)
    }
  }
  End
}

///|
// Keep only validated section extents. Record payloads are decoded on demand
// when the caller scans each section, including runs spanning record boundaries.
async fn record_sections(file : @fs.File, format : HexFormat) -> Array[Section] {
  let reader = RecordReader::new(file, format, 0L)
  let sections = []
  let mut begin = 0L
  let mut size = 0L
  let mut expected = 0L
  fn finish() -> Unit {
    if size > 0 {
      sections.push(Records(format, begin, size))
      size = 0
    }
  }
  for ;; {
    match reader.next() {
      End => {
        finish()
        return sections
      }
      Boundary => finish()
      Payload(at, address, bytes) => {
        if bytes.is_empty() {
          continue
        }
        if address != expected {
          finish()
        }
        if size == 0 {
          begin = at
        }
        expected = address + bytes.length().to_int64()
        size += bytes.length().to_int64()
      }
    }
  }
}

///|
pub async fn write_records(
  file : @fs.File,
  format : HexFormat,
  offset : Int64,
  length : Int64,
  writer : &@io.BinaryWriter,
) -> Unit {
  let reader = RecordReader::new(file, format, offset)
  let mut remaining = length
  while remaining > 0 {
    guard reader.next() is Payload(_, _, bytes) &&
      bytes.length().to_int64() <= remaining else {
      raise @io.ReaderError::UnexpectedEof
    }
    writer.write(bytes)
    remaining -= bytes.length().to_int64()
  }
}
