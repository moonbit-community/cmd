///|
fn byte_feed(data : Bytes, chunk : Int32) -> @io.MemoryReader {
  @io.MemoryReader(
    // Public in-memory pipe writes rendezvous with reads, so a read cannot
    // combine these independently completed chunks into a larger transfer.
    writer => {
      for offset = 0; offset < data.length(); offset = offset + chunk {
        writer.write(data[offset:(offset + chunk).min(data.length())])
      }
    },
  )
}

///|
async test "forced streams preserve an uncompressed suffix across input buffer boundaries" {
  let tail = b"PK\x03x" + Bytes::make(140000, 0xff)
  for chunk in [257, 65536] {
    let input = byte_feed(abc + tail, chunk)
    defer input.close()
    let output = Collected::new()
    let report = decode_report(
      input,
      output,
      test_only=false,
      handling=ForceStream,
    )
    assert_eq(Bytes::from_array(output.bytes), b"abc" + tail)
    assert_eq(
      report.sizes.compressed,
      (abc.length() + tail.length()).to_int64(),
    )
    assert_eq(report.sizes.uncompressed, (3 + tail.length()).to_int64())
    assert_eq(report.sizes.overhead, 0L)
  }
}

///|
async test "gzip Reader handles byte feeds through optional headers and members" {
  let header = b"\x1f\x8b\x08\x1f\x00\x00\x00\x00\x00\xff\x03\x00abcname\x00comment\x00"
  let gzip_member = header + b"\x76\x88" + abc[10:].to_owned()
  for chunk in [1, 2, 7] {
    let input = byte_feed(gzip_member + abc + b"\x00\x00", chunk)
    defer input.close()
    let output : Collected = Collected::new()
    assert_true(!decode_reader(input, output, false))
    assert_eq(Bytes::from_array(output.bytes), b"abcabc")
  }
  let input = byte_feed(abc, 1)
  defer input.close()
  let buffer = FixedArray::make(64, b'\x00')
  for _ in 0..<abc.length() {
    assert_eq(input.read_into(buffer.mut_view()), 1)
  }
  assert_eq(input.read_into(buffer.mut_view()), 0)
  let long_header = b"\x1f\x8b\x08\x0a\x00\x00\x00\x00\x00\xff" +
    Bytes::make(70000, b'n') +
    b"\x00"
  let long_input = cursor(long_header + b"\xf2\x70" + abc[10:].to_owned())
  defer long_input.close()
  let output : Collected = Collected::new()
  assert_true(!decode_reader(long_input, output, false))
  assert_eq(Bytes::from_array(output.bytes), b"abc")
}

///|
async test "gzip reports header events before payloads and counts all concatenated members" {
  let header = b"\x1f\x8b\x08\x0c\x01\x00\x00\x00\x00\x03\x03\x00extpath/\xff\x00"
  let named = header + abc[10:].to_owned()
  let empty = b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03\x03\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  let source = byte_feed(named + empty, 1)
  defer source.close()
  let output = Collected::new()
  let positions = []
  let names = []
  let report = decode_report(
    source,
    output,
    test_only=false,
    name_limit=6,
    on_extra=length => {
      assert_eq(length, 3)
      positions.push(-1)
    },
    on_header=info => {
      positions.push(output.bytes.length())
      names.push(info.original_name)
      if info.mtime == 1U {
        assert_eq(info.length, header.length().to_int64())
      }
    },
  )
  assert_eq(positions, [-1, 0, 3])
  assert_eq(names, [Some(b"path/\xff"), None])
  assert_eq(
    report.sizes.compressed,
    (named.length() + empty.length()).to_int64(),
  )
  assert_eq(report.sizes.uncompressed, 3L)
  assert_eq(report.sizes.overhead, 0L)
  assert_eq(report.crc, 0U)
  assert_true(report.tail is End)
  for (suffix, zeros) in [(b"\x00\x00", true), (b"\x00!", false)] {
    let source = byte_feed(abc + suffix, 1)
    defer source.close()
    let result = decode_report(source, output, test_only=true)
    assert_eq(result.tail is Zeros, zeros)
    assert_eq(result.tail is Garbage, !zeros)
    assert_eq(result.sizes.overhead, 0L)
  }
}

///|
async test "gzip encoder reports the exact emitted size including original filename" {
  let data = Bytes::makei(180000, i => ((i * i + i / 400) & 255).to_byte())
  let source = cursor(data)
  defer source.close()
  let output = Collected::new()
  let observed = []
  encode(source, output, original_name=b"A\xff", on_sizes=sizes => {
    assert_eq(sizes.compressed, output.bytes.length().to_int64())
    assert_eq(sizes.uncompressed, data.length().to_int64())
    assert_eq(sizes.overhead, 21L)
    observed.push(sizes.compressed)
  })
  let encoded = byte_feed(Bytes::from_array(output.bytes), 2049)
  defer encoded.close()
  let sink = Collected::new()
  let decoded = decode_report(encoded, sink, test_only=true, name_limit=2)
  assert_eq(observed, [decoded.sizes.compressed])
  assert_eq(decoded.sizes.uncompressed, data.length().to_int64())
  assert_eq(decoded.sizes.overhead, 21L)
  assert_eq(sink.bytes.length(), 0)
}

///|
async test "maximum gzip extra field preserves the following name comment and member" {
  let prefix = b"\x1f\x8b\x08\x1e\x00\x00\x00\x00\x00\xff\xff\xff"
  let header = prefix + Bytes::make(65535, b'\xab') + b"x\x00y\x00"
  // GNU cksum -a crc32b gives 0x4505682c for the complete header.
  let gzip_member = header + b"\x2c\x68" + abc[10:].to_owned()
  for chunk in [8192, 65536] {
    let input = byte_feed(abc + gzip_member, chunk)
    defer input.close()
    let output = Collected::new()
    assert_false(decode_reader(input, output, false))
    assert_eq(Bytes::from_array(output.bytes), b"abcabc")
  }
}

///|
async test "gzip Reader preserves prefixes for every fixed-member truncation" {
  for length in 0..<abc.length() {
    let input = byte_feed(abc[:length].to_owned(), 1)
    defer input.close()
    let output : Collected = Collected::new()
    try decode_reader(input, output, false) catch {
      GzipError(message) => assert_eq(message, "unexpected end of file")
      err => raise err
    } noraise {
      _ => fail("must reject truncation at \{length}")
    }
    let expected = if length <= 11 {
      b""
    } else if length == 12 {
      b"a"
    } else if length == 13 {
      b"ab"
    } else {
      b"abc"
    }
    assert_eq(Bytes::from_array(output.bytes), expected)
  }
}

///|
async test "gzip stored blocks span input and output buffers" {
  let payload = Bytes::makei(131075, index => (index % 251).to_byte())
  let raw = DeflateBits::new()
  // An empty fixed block leaves the stored block header in the bit cursor.
  raw.put(2U, 3)
  raw.put(0U, 7)
  raw.stored(payload[:], finish=true)
  let input = cursor(raw.drain())
  defer input.close()
  let bits = Bits::new(input)
  let output : Collected = Collected::new()
  let (checksum, size) = Inflater::new(output, false).inflate_member(bits)
  assert_eq(checksum, 0x046ccc0eU)
  assert_eq(size, payload.length().to_int64())
  assert_eq(Bytes::from_array(output.bytes), payload)
  assert_true(bits.next_byte() is None)
}

///|
async test "gzip Reader rejects reserved blocks stored lengths and absent history" {
  // Independent raw vectors: BTYPE=3; stored LEN/NLEN mismatch; fixed length
  // three at distance one before any literal has established output history.
  for raw in [b"\x07", b"\x01\x01\x00\xff\xffx", b"\x03\x02"] {
    let input = byte_feed(raw, 1)
    defer input.close()
    let output : Collected = Collected::new()
    try Inflater::new(output, false).inflate_member(Bits::new(input)) catch {
      GzipError(_) => ()
      err => raise err
    } noraise {
      _ => fail("must reject corrupt raw DEFLATE")
    }
    assert_eq(output.bytes.length(), 0)
  }
}

///|
test "gzip Huffman tables match canonical codes including secondary entries" {
  let lengths = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 15]
  let tree = huffman(lengths[:], main_bits=9)
  let unused = cursor(b"")
  defer unused.close()
  // The canonical codes are 0, 10, 110, ... and finally fifteen ones.
  for symbol, length in lengths {
    let code = (1 << symbol) - 1
    let bits = Bits::new(unused)
    bits.pending = code.reinterpret_as_uint()
    bits.available = length
    assert_eq(tree.buffered(bits), Some(symbol))
    assert_eq(bits.available, 0)
  }
  for available in [0, 1] {
    let tree = huffman([available])
    let bits = Bits::new(unused)
    bits.pending = available.reinterpret_as_uint()
    bits.available = available
    try tree.buffered(bits) catch {
      GzipError(message) => assert_eq(message, "invalid Huffman code")
      err => raise err
    } noraise {
      _ => fail("must reject an unassigned code")
    }
  }
  for lengths in [[1, 1, 1], [2, 2], [16]] {
    try huffman(lengths[:]) catch {
      GzipError(_) => ()
      err => raise err
    } noraise {
      _ => fail("must reject invalid tree")
    }
  }
}

///|
priv struct LimitedWriter {
  controller : @io.BinaryWriterController
  bytes : Array[Byte]
  mut remaining : Int32
  mut calls : Int32
}

///|
impl @io.BinaryWriter for LimitedWriter

///|
impl @io.BinaryWriterImpl for LimitedWriter with fn name(_) {
  "LimitedWriter"
}

///|
impl @io.BinaryWriterImpl for LimitedWriter with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryWriterImpl for LimitedWriter with fn flush_partial_data(_) {
  ()
}

///|
impl @io.BinaryWriterImpl for LimitedWriter with fn raw_write_impl(
  self,
  data,
  offset~,
  len~,
) {
  self.calls += 1
  guard self.remaining > 0 else { fail("fixture writer failure") }
  let count = len.min(self.remaining)
  for index in offset..<(offset + count) {
    self.bytes.push(data[index])
  }
  self.remaining -= count
  count
}

///|
async test "gzip Reader preserves read errors and never retries a failed writer" {
  let input = @io.MemoryReader(writer => {
    writer.write(abc[:15])
    @async.sleep(5)
    fail("fixture reader failure")
  })
  defer input.close()
  let output : Collected = Collected::new()
  try decode_reader(input, output, false) catch {
    @io.ReaderError::TransportError(cause, ..) =>
      assert_true(cause.to_string().contains("fixture reader failure"))
    error => raise error
  } noraise {
    _ => fail("must propagate reader failure")
  }
  assert_eq(Bytes::from_array(output.bytes), b"abc")
  let encoded : Collected = Collected::new()
  let source = cursor(Bytes::make(100000, b'a'))
  defer source.close()
  encode(source, encoded)
  let compressed = cursor(Bytes::from_array(encoded.bytes))
  defer compressed.close()
  let limited : LimitedWriter = {
    controller: @io.BinaryWriterController(),
    bytes: [],
    remaining: 17,
    calls: 0,
  }
  try decode_reader(compressed, limited, false) catch {
    @io.WriterError::TransportError(cause, ..) =>
      assert_true(cause.to_string().contains("fixture writer failure"))
    error => raise error
  } noraise {
    _ => fail("must propagate writer failure")
  }
  assert_eq(limited.calls, 2)
  assert_eq(Bytes::from_array(limited.bytes), Bytes::make(17, b'a'))
}

///|
async test "gzip backreferences cannot use the preceding member's history" {
  // The second member starts with a length-three match at distance one.
  let data = abc +
    abc[:10].to_owned() +
    b"\x03\x02\x00" +
    Bytes::make(8, b'\x00')
  for chunk in [1, data.length()] {
    let input = byte_feed(data, chunk)
    defer input.close()
    let output = Collected::new()
    try decode_reader(input, output, false) catch {
      GzipError(message) =>
        assert_eq(message, "distance exceeds output history")
      err => raise err
    } noraise {
      _ => fail("expected a member-local distance error")
    }
    assert_eq(Bytes::from_array(output.bytes), b"abc")
  }
}

///|
async test "gzip propagates a short trailer write without reporting completion" {
  // The empty member's last byte falls outside the writer's quota.
  let output : LimitedWriter = {
    controller: @io.BinaryWriterController(),
    bytes: [],
    remaining: 19,
    calls: 0,
  }
  let input = cursor(b"")
  defer input.close()
  let mut reported = false
  try encode(input, output, on_sizes=_ => reported = true) catch {
    @io.WriterError::TransportError(cause, ..) =>
      assert_true(cause.to_string().contains("fixture writer failure"))
    err => raise err
  } noraise {
    _ => fail("expected a trailer write failure")
  }
  assert_eq(output.bytes.length(), 19)
  assert_false(reported)
}
