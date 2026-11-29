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
