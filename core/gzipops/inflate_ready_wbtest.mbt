///|
async test "gzip synchronous decoding preserves exact full literal buffers and trailer ownership" {
  // Literal A has the independent RFC1951 fixed code 01110001 (MSB first).
  // The bit writer takes the reversed eight-bit value.
  // IEEE checksums of the literal payloads from GNU cksum -a crc32b.
  for
    (count, expected_crc) in [
      (65535, 0x9e8e8887U),
      (65536, 0xa09b0680U),
      (65537, 0x3ec186adU),
      (131072, 0x0fc3aa76U),
    ] {
    let raw = DeflateBits::new()
    raw.put(3U, 3)
    for _ in 0..<count {
      raw.put(142U, 8)
    }
    raw.put(0U, 7)
    raw.align()
    let encoded = raw.drain() + b"trailer"
    let reader = cursor(encoded)
    defer reader.close()
    let bits = Bits::new(reader)
    let output : Collected = Collected::new()
    let (checksum, size) = Inflater::new(output, false).inflate_member(bits)
    let expected = Bytes::make(count, b'A')
    assert_eq(Bytes::from_array(output.bytes), expected)
    assert_eq(checksum, expected_crc)
    assert_eq(size, count.to_int64())
    for byte in b"trailer" {
      assert_eq(bits.next_byte(), Some(byte))
    }
  }
}

///|
async test "gzip synchronous match tail preserves overlap across a full output buffer" {
  // 65,535 literals followed by length258/distance1; both symbols use the
  // fixed RFC1951 alphabet. Padding bytes keep the token on the ready path.
  let raw = DeflateBits::new()
  raw.put(3U, 3)
  for _ in 0..<65535 {
    raw.put(142U, 8)
  }
  raw.put(163U, 8) // reversed fixed symbol285
  raw.put(0U, 5) // distance1
  raw.put(0U, 7) // end of block
  raw.align()
  let reader = cursor(raw.drain() + b"trailer")
  defer reader.close()
  let bits = Bits::new(reader)
  let output : Collected = Collected::new()
  let (checksum, size) = Inflater::new(output, false).inflate_member(bits)
  let expected = Bytes::make(65535 + 258, b'A')
  assert_eq(Bytes::from_array(output.bytes), expected)
  assert_eq(checksum, 0xa647c320U)
  assert_eq(size, 65793L)
  assert_eq(bits.next_byte(), Some(b't'))
}

///|
async test "gzip decodes a maximum-width match with exactly six input bytes" {
  // The all-ones code in each tree is 15 bits. The extra fields encode
  // length 257 and distance 32768, consuming all 48 bits of the input.
  fn long_tree(
    first : Int32,
    last : Int32,
    main_bits : Int32,
  ) -> Huffman raise {
    let lengths = Array::make(last + 1, 0)
    for i in 0..<15 {
      lengths[first + i] = i + 1
    }
    lengths[last] = 15
    huffman(lengths[:], main_bits~)
  }
  let input = cursor(b"\xff\x7f\xff\xff\xff\xff")
  defer input.close()
  let bits = Bits::new(input)
  assert_true(bits.refill())
  let output = Inflater::new(Collected::new(), false)
  let history = FixedArray::make(32768, b'a')
  output.append(history, 0, history.length())
  let step = compressed_ready(
    bits,
    long_tree(256, 284, 9),
    long_tree(0, 29, 6),
    output,
  )
  assert_true(step is NeedInput)
  assert_eq(bits.available, 0)
  assert_eq(bits.position, 6)
  assert_eq(output.count, 32768 + 257)
  assert_eq(output.pending[output.count - 1], b'a')
}
