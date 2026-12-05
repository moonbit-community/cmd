///|
fn deflate_noise(count : Int32) -> Bytes {
  let mut state = 0x6d2b79f5U
  Bytes::makei(count, _ => {
    state = state ^ (state << 13)
    state = state ^ (state >> 17)
    state = state ^ (state << 5)
    (state >> 24).to_byte()
  })
}

///|
async test "gzip levels round-trip short, incompressible and multi-block inputs" {
  let noise = deflate_noise(65536)
  let chunk = Bytes::makei(65536, i => (i % 32).to_byte())
  for level in 1..<=9 {
    for data in [b"abc", noise, chunk + chunk + Bytes::make(65536, b'a')] {
      let encoded = Collected::new()
      let input = cursor(data)
      defer input.close()
      encode(input, encoded, level~)
      let bytes = Bytes::from_array(encoded.bytes)
      assert_eq(@flate.inflate_exact(bytes[10:bytes.length() - 8]), data)
      if data.length() > 65536 {
        assert_true(bytes.length() < data.length() / 32)
      }
      let decoded = Collected::new()
      assert_false(decode(bytes, decoded, false))
      assert_eq(Bytes::from_array(decoded.bytes), data)
    }
  }
}

///|
async test "gzip encodes binary member names and rejects embedded NUL before output" {
  let output = Collected::new()
  let source = cursor(b"abc")
  defer source.close()
  try encode(source, output, original_name=b"bad\x00name") catch {
    GzipError(message) =>
      assert_eq(message, "gzip member name contains a NUL byte")
    err => raise err
  } noraise {
    _ => fail("expected an invalid header error")
  }
  assert_true(output.bytes.is_empty())
  encode(
    source,
    output,
    original_name=b"a\xff",
    mtime=0x12345678U,
    os_code=b'\x03',
  )
  let encoded = Bytes::from_array(output.bytes)
  assert_eq(
    encoded[:13].to_owned(),
    b"\x1f\x8b\x08\x08\x78\x56\x34\x12\x00\x03a\xff\x00",
  )
  let decoded = Collected::new()
  assert_false(decode(encoded, decoded, false))
  assert_eq(Bytes::from_array(decoded.bytes), b"abc")
}

///|
async test "gzip encoding levels preserve envelope checksum and empty payloads" {
  for level in 1..<=9 {
    let encoded : Collected = Collected::new()
    let input = cursor(b"")
    defer input.close()
    encode(input, encoded, level~)
    let data = Bytes::from_array(encoded.bytes)
    assert_eq(data[:8].to_owned(), b"\x1f\x8b\x08\x00\x00\x00\x00\x00")
    assert_eq(
      data[8],
      if level == 1 {
        b'\x04'
      } else if level == 9 {
        b'\x02'
      } else {
        b'\x00'
      },
    )
    assert_eq(data[9], b'\xff')
    assert_eq(data[10:].to_owned(), b"\x03\x00\x00\x00\x00\x00\x00\x00\x00\x00")
    let output : Collected = Collected::new()
    assert_true(!decode(data, output, false))
    assert_true(output.bytes.is_empty())
  }
}

///|
async test "rsyncable compression preserves bytes and counts across fragmented reads" {
  let data = deflate_noise(88000) + Bytes::make(12000, b'\x00')
  async fn compressed(chunk : Int32) -> Bytes {
    let input = byte_feed(data, chunk)
    defer input.close()
    let encoded = Collected::new()
    encode(input, encoded, rsyncable=true, on_sizes=sizes => {
      assert_eq(sizes.uncompressed, data.length().to_int64())
      assert_eq(sizes.compressed, encoded.bytes.length().to_int64())
      assert_eq(sizes.overhead, 18L)
    })
    Bytes::from_array(encoded.bytes)
  }
  let whole = compressed(65536)
  assert_true(compressed(113) == whole)
  assert_true(@flate.inflate_exact(whole[10:whole.length() - 8]) == data)
}

///|
test "rsyncable windows fill before the first hit and bound runs of equal bytes" {
  let window = RsyncWindow::new()
  let zeros = Bytes::make(4096, b'\x00')
  assert_eq(window.boundary(zeros[:]), None)
  assert_eq(window.boundary(b"\x00"[:]), Some(1))
  assert_eq(window.boundary(zeros[:257]), None)
  assert_eq(window.boundary(zeros[:1]), Some(1))
}
