///|
test "streaming SHA1 matches standard vectors across padding boundaries" {
  for length in [0, 1, 55, 56, 63, 64, 65, 127, 128, 129, 65535, 65536, 65537] {
    let bytes = Bytes::makei(length, i => (i * 37 % 256).to_byte())
    let expected = @crypto.sha1(bytes).unsafe_reinterpret_as_bytes()
    for chunk_size in [1, 7, 64, 65536] {
      let hasher = fixed_hasher(Sha1)
      for offset = 0; offset < length; offset = offset + chunk_size {
        (hasher.update)(
          bytes[offset:(offset + chunk_size).min(length)].to_owned(),
        )
      }
      assert_eq((hasher.finish)(length.to_uint64()), expected)
    }
  }
}

///|
async test "SHA1 readers hash the requested byte views across block boundaries" {
  let source = Bytes::makei(4096, i => (i * 73 + 17).to_byte())
  for start in 0..<16 {
    for length in [63, 64, 65, 127, 128, 129, 2049] {
      let input = source[start:start + length]
      let expected = @crypto.sha1(input.to_owned()).unsafe_reinterpret_as_bytes()
      for split in [0, 1, 7, 63, 64, 65] {
        let split = split.min(length)
        let reader = @io.MemoryReader(writer => {
          writer.write(input[:split])
          writer.write(input[split:])
        })
        defer reader.close()
        let (digest, size) = digest_reader(
          { algorithm: Fixed(Sha1), bits: 160, },
          reader,
        )
        assert_eq(digest, expected)
        assert_eq(size, length.to_uint64())
      }
    }
  }
}

///|
async test "IEEE CRC-32 starts at zero and extends in GNU output byte order" {
  for
    (input, expected) in [
      (b"", b"\x00\x00\x00\x00"),
      (b"123456789", b"\xcb\xf4\x39\x26"),
    ] {
    let reader = @io.MemoryReader(writer => {
      for i in 0..<input.length() {
        writer.write(input[i:i + 1])
      }
    })
    defer reader.close()
    let (digest, size) = digest_reader({ algorithm: Crc32b, bits: 32, }, reader)
    assert_eq(digest, expected)
    assert_eq(size, input.length().to_uint64())
  }
}

///|
async test "invalid digest widths fail before reading and fixed prefixes preserve bytes" {
  let reader = @io.MemoryReader(writer => writer.write(b"abc"))
  defer reader.close()
  let invalid : Array[DigestSpec] = [
    { algorithm: Sha2, bits: 128, },
    { algorithm: Sha3, bits: 0, },
    { algorithm: Blake2b, bits: 7, },
    { algorithm: Fixed(Sha1), bits: 168, },
    { algorithm: Crc, bits: -8, },
  ]
  for spec in invalid {
    let result = Ok(digest_reader(spec, reader)) catch { error => Err(error) }
    assert_true(result is Err(Failure::Failure(_)))
  }
  let (prefix, size) = digest_reader(
    { algorithm: Fixed(Md5), bits: 24, },
    reader,
  )
  assert_eq(prefix, b"\x90\x01\x50")
  assert_eq(size, 3UL)
}
