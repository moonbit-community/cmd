///|
async test "base32 GNU 9.11 final padding and failure prefixes" {
  // Independently specified by coreutils v9.11 tests/basenc/basenc.pl and
  // the pinned gnulib decode_8 canonical-tail and partial-output contract.
  for
    (input, expected, invalid) in [
      (b"MFRGG", b"abc", false),
      (b"MFRGG===", b"abc", false),
      (b"MFRGGZDFMFRGG", b"abcdeabc", false),
      (b"IE", b"A", false),
      (b"IFBA", b"AB", false),
      (b"IFBEG", b"ABC", false),
      (b"IFBA====\nIE", b"ABA", false),
      (b"IFBA====\nIFBA====", b"ABAB", false),
      (b"MFRGGZDF=", b"abcde", true),
      (b"MZ======", b"f", true),
      (b"MZXR====", b"fo", true),
      (b"MZXW7===", b"foo", true),
      (b"MZXW6YR=", b"foob", true),
      (b"MY=", b"", true),
      (b"MFRGGZDFMY=", b"abcde", true),
      (b"MY!", b"f", true),
    ] {
    let reader = @io.MemoryReader(writer => writer.write(input))
    defer reader.close()
    let output : Base32Output = {
      acknowledged: None,
      max_write: 2,
      controller: @io.BinaryWriterController(),
      bytes: [],
      calls: 0,
      fail_after: 100,
    }
    let rejected = try {
      decode_stream(reader, false, output)
      false
    } catch {
      @basenc.DecodeError(message) => {
        assert_eq(message, "base32: invalid input")
        true
      }
      err => raise err
    }
    assert_eq(rejected, invalid)
    assert_eq(Bytes::from_array(output.bytes), expected)
  }
}

///|
async test "base32 failure-prefix output errors are never replayed" {
  for input in [b"MFRGGZDF!", b"MFRGGZ=="] {
    let reader = @io.MemoryReader(writer => writer.write(input))
    defer reader.close()
    let output : Base32Output = {
      acknowledged: None,
      max_write: 2,
      controller: @io.BinaryWriterController(),
      bytes: [],
      calls: 0,
      fail_after: 1,
    }
    assert_true(
      try {
        decode_stream(reader, false, output)
        false
      } catch {
        @basenc.DecodeError(message) => {
          assert_true(message.contains("base32 output failed"))
          true
        }
        err => raise err
      },
    )
    assert_eq(Bytes::from_array(output.bytes), b"ab")
    assert_eq(output.calls, 2)
  }
}
