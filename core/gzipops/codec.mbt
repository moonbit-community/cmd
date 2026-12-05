///|
/// Stream format errors and unsupported compression levels. I/O errors
/// propagate from the supplied reader or writer.
pub suberror GzipError {
  GzipError(String)
}

///|
/// Header metadata for a validated gzip member. The raw filename is present
/// only when capture was requested for the first member.
pub(all) struct Header {
  mtime : UInt32
  original_name : Bytes?
  length : Int64
}

///|
/// Compressed and uncompressed byte counts. A single member's overhead
/// includes its header and eight-byte trailer. Joined members use zero.
pub(all) struct Sizes {
  compressed : Int64
  uncompressed : Int64
  overhead : Int64
}

///|
/// Bytes following the final member.
pub(all) enum Tail {
  End
  Zeros
  Garbage
}

///|
/// Stream totals, the last member's CRC-32 and the kind of trailing data.
pub(all) struct DecodeReport {
  sizes : Sizes
  crc : UInt32
  tail : Tail
}

///|
pub(all) enum InputHandling {
  GzipOnly
  ForceStream
  ForceList
}

///|
pub(all) enum HeaderIssue {
  UnknownMethod(Byte)
  Encrypted
  ReservedFlags(Byte)
  HeaderCrc(stored~ : UInt32, computed~ : UInt32)
}

///|
async fn gzip_header(
  bits : Bits,
  first : Byte,
  second : Byte,
  name_limit : Int32?,
  on_extra : (async (Int32) -> Unit)?,
  on_issue : (async (HeaderIssue) -> Unit)?,
) -> Header {
  let start = bits.base + bits.position.to_int64() - 2L
  let header = FixedArray::make(12, b'\x00')
  header[0] = first
  header[1] = second
  header[2] = bits.take(8).to_byte()
  guard header[2] == b'\x08' else {
    if on_issue is Some(report) {
      report(UnknownMethod(header[2]))
    }
    raise GzipError("unsupported compression method")
  }
  header[3] = bits.take(8).to_byte()
  let flags = header[3].to_int()
  if (flags & 0x20) != 0 {
    if on_issue is Some(report) {
      report(Encrypted)
    }
    raise GzipError("reserved gzip header flags")
  }
  if (flags & 0xc0) != 0 {
    guard on_issue is Some(report) else {
      raise GzipError("reserved gzip header flags")
    }
    report(ReservedFlags(header[3]))
  }
  for index in 4..<10 {
    header[index] = bits.take(8).to_byte()
  }
  let mtime = header.unsafe_reinterpret_as_bytes().unsafe_read_uint32_le(4)
  guard (flags & 0x1e) != 0 else {
    return { mtime, original_name: None, length: 10L, }
  }
  let (prefix_length, extra_length) = if (flags & 4) != 0 {
    header[10] = bits.take(8).to_byte()
    header[11] = bits.take(8).to_byte()
    (12, header[10].to_int() | (header[11].to_int() << 8))
  } else {
    (10, 0)
  }
  let verify_crc = (flags & 2) != 0
  if (flags & 4) != 0 && on_extra is Some(visit) {
    visit(extra_length)
  }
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
  let name = if (flags & 8) != 0 && name_limit is Some(_) {
    Some(@buffer.Buffer())
  } else {
    None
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
      if bit == 8 && name is Some(captured) && name_limit is Some(limit) {
        let size = end.unwrap_or(len)
        guard captured.length() + size <= limit else {
          raise GzipError("corrupted input -- file name too large")
        }
        captured.write_bytesview(chunk[:size])
      }
      bits.position += len
      if end is Some(_) {
        break
      }
    }
  }
  if verify_crc {
    let computed = crc & 0xffffU
    let stored = bits.take(16).reinterpret_as_uint()
    if stored != computed {
      guard on_issue is Some(report) else {
        raise GzipError("header checksum mismatch")
      }
      report(HeaderCrc(stored~, computed~))
    }
  }
  {
    mtime,
    original_name: name.map(buffer => buffer.to_bytes()),
    length: bits.base + bits.position.to_int64() - start,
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
  decode_report(input, output, test_only~).tail is Garbage
}

///|
/// Decode and validate every member, counting bytes across the whole stream.
/// Capture the first member's optional filename only up to the supplied limit.
/// The extra-field callback precedes its data. Each successful header callback
/// precedes the member's decompressed bytes.
/// ForceStream copies unrecognized input through EOF, including trailing bytes.
/// ForceList diagnoses a short unrecognized prefix. A header issue callback
/// may return to continue past reserved flags or a header CRC mismatch.
pub async fn decode_report(
  input : &@io.BinaryReader,
  output : &@io.BinaryWriter,
  test_only~ : Bool,
  name_limit? : Int32,
  on_header? : async (Header) -> Unit,
  on_extra? : async (Int32) -> Unit,
  handling~ : InputHandling = GzipOnly,
  on_issue? : async (HeaderIssue) -> Unit,
) -> DecodeReport {
  let bits = Bits::new(input)
  let mut members = 0
  let mut uncompressed = 0L
  let mut overhead = 0L
  let mut crc = 0U
  let mut tail = Tail::End
  while bits.next_byte() is Some(first) {
    if members > 0 && first == b'\x00' && !(handling is ForceStream) {
      tail = Zeros
      while bits.next_byte() is Some(byte) {
        if byte != b'\x00' {
          tail = Garbage
          break
        }
      }
      break
    }
    let next = bits.next_byte()
    if handling is ForceStream &&
      !(first == b'\x1f' && next is Some(b'\x8b' | b'\x9e')) {
      let copied = bits.copy_unrecognized(
        first,
        next,
        output,
        test_only,
        first_member=members == 0,
      )
      return {
        sizes: {
          compressed: bits.base + bits.end.to_int64(),
          uncompressed: uncompressed + copied,
          overhead: 0L,
        },
        crc,
        tail: End,
      }
    }
    guard next is Some(second) else {
      if handling is ForceList && members > 0 {
        tail = Garbage
        break
      }
      raise GzipError(
        if first == b'\x00' || handling is ForceList {
          "not in gzip format"
        } else {
          "unexpected end of file"
        },
      )
    }
    guard first == b'\x1f' && second is (b'\x8b' | b'\x9e') else {
      if members > 0 {
        tail = Garbage
        break
      }
      raise GzipError("not in gzip format")
    }
    let header = gzip_header(
      bits,
      first,
      second,
      if members == 0 {
        name_limit
      } else {
        None
      },
      on_extra,
      on_issue,
    )
    if on_header is Some(visit) {
      visit(header)
    }
    overhead = if members == 0 { header.length + 8L } else { 0L }
    let (checksum, size) = inflate(bits, output, test_only)
    let expected_crc = bits.uint32_le()
    let expected_size = bits.uint32_le()
    guard expected_crc == checksum else {
      let message = "invalid compressed data--crc error"
      raise GzipError(
        if expected_size == size.to_uint() {
          message
        } else {
          message + "\ninvalid compressed data--length error"
        },
      )
    }
    guard expected_size == size.to_uint() else {
      raise GzipError("invalid compressed data--length error")
    }
    uncompressed += size
    crc = checksum
    members += 1
  }
  guard members > 0 || handling is ForceStream else {
    raise GzipError(
      if handling is ForceList {
        "not in gzip format"
      } else {
        "unexpected end of file"
      },
    )
  }
  {
    sizes: {
      compressed: bits.base + bits.end.to_int64(),
      uncompressed,
      overhead: if tail is End {
        overhead
      } else {
        0L
      },
    },
    crc,
    tail,
  }
}

///|
/// Write one gzip member. The optional original name is stored as raw bytes.
/// The timestamp is in Unix seconds, with zero indicating an omitted time.
/// Rsyncable encoding makes byte-aligned blocks at content-dependent positions.
/// The size callback runs after the complete trailer has been written.
pub async fn encode(
  input : &@io.BinaryReader,
  output : &@io.BinaryWriter,
  level~ : Int32 = 6,
  rsyncable~ : Bool = false,
  original_name? : Bytes,
  mtime~ : UInt32 = 0U,
  os_code~ : Byte = b'\xff',
  on_sizes? : async (Sizes) -> Unit,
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
  let mut size = 0L
  let overhead = 18L +
    original_name.map(name => name.length().to_int64() + 1L).unwrap_or(0L)
  let mut compressed = overhead
  let window = if rsyncable { Some(RsyncWindow::new()) } else { None }
  async fn write_block(bytes : BytesView, action : @flate.DeflateAction) {
    for offset = 0 {
      let step = encoder.step(bytes[offset:], output_buf.mut_view(), action~)
      if step.produced > 0 {
        output.write(output_buf.unsafe_reinterpret_as_bytes()[:step.produced])
        compressed += step.produced.to_int64()
      }
      match step.status {
        NeedMoreOutput => continue offset + step.consumed
        NeedMoreInput | Done => break
      }
    }
  }
  for ;; {
    let n = input.read_into(input_buf.mut_view())
    let bytes = input_buf.unsafe_reinterpret_as_bytes()[:n]
    if n == 0 {
      write_block(bytes, Finish)
      break
    }
    crc = @crc32.update(crc, bytes)
    size += n.to_int64()
    let mut start = 0
    if window is Some(window) {
      while window.boundary(bytes[start:]) is Some(length) {
        write_block(bytes[start:start + length], SyncFlush)
        start += length
      }
    }
    if start < n {
      write_block(bytes[start:], Continue)
    }
  }
  output_buf.unsafe_write_uint32_le(0, crc)
  output_buf.unsafe_write_uint32_le(4, size.to_uint())
  output.write(output_buf.unsafe_reinterpret_as_bytes()[:8])
  if on_sizes is Some(report) {
    report({ compressed, uncompressed: size, overhead, })
  }
}
