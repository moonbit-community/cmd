///|
async fn scan_strings(
  data : Bytes,
  minimum : Int32,
  encoding~ : Encoding = SevenBit,
  whitespace~ : Bool = false,
  prefix~ : Bool = false,
  radix~ : Int32? = None,
  separator~ : String = "\n",
) -> Bytes {
  let input = @io.MemoryReader(writer => writer.write(data))
  defer input.close()
  let output = @io.MemoryReader(writer => {
    write_runs(
      input,
      writer,
      "-",
      minimum.to_int64(),
      prefix,
      radix,
      encoding,
      whitespace~,
      separator~,
    )
  })
  defer output.close()
  output.read_all()
}

///|
async test "strings custom separator preserves accepted final and empty runs" {
  assert_eq(scan_strings(b"abc\x00def\x00no", 3, separator="<>"), b"abc<>def<>")
  assert_eq(scan_strings(b"abc\x00def", 3, separator=""), b"abcdef")
  assert_eq(scan_strings(b"ab\x00", 3, separator="<>"), b"")
  assert_eq(
    scan_strings(b"abc", 3, prefix=true, radix=Some(10), separator="|"),
    b"{standard input}:       0 abc|",
  )
}

///|
async test "strings keeps printable runs and minimum length" {
  assert_eq(scan_strings(b"xxhello\x00world\nno", 4), b"xxhello\nworld\n")
  assert_eq(scan_strings(b"ab\tcd\x00\xffabcd", 4), b"ab\tcd\nabcd\n")
  assert_eq(scan_strings(b"ab\xffcd\x00", 4, encoding=EightBit), b"ab\xffcd\n")
  assert_eq(scan_strings(b"", 4), b"")
}

///|
async test "strings crosses chunks and streams long printable runs" {
  let text = "x".repeat(65533) +
    "\u0000abcdef\u0000short\u0000" +
    "z".repeat(131073)
  let expected = "{standard input}:       0 " +
    "x".repeat(65533) +
    "\n{standard input}:   65534 abcdef\n{standard input}:   65547 " +
    "z".repeat(131073) +
    "\n"
  assert_eq(
    scan_strings(@utf8.encode(text), 6, prefix=true, radix=Some(10)),
    @utf8.encode(expected),
  )
  assert_eq(scan_strings(b"abcdef", 7), b"")
}

///|
priv suberror StringsInputError {
  StringsInputError
}

///|
async test "strings retains completed output before a producer error" {
  for (bytes, expected) in [(b"abcdef", b"abcdef\nerror"), (b"ab", b"error")] {
    let input = @io.MemoryReader(writer => {
      writer.write(bytes)
      @async.sleep(1)
      raise StringsInputError
    })
    defer input.close()
    let output = @io.MemoryReader(writer => {
      write_runs(input, writer, "-", 4, false, None, SevenBit) catch {
        error if @stream.transport_cause(error) is StringsInputError =>
          writer.write(b"error")
        error => raise error
      }
    })
    defer output.close()
    assert_eq(output.read_all(), expected)
  }
}

///|
async test "a large minimum buffers only the characters present" {
  let input = @io.MemoryReader(writer => writer.write(b"short text"))
  defer input.close()
  let output = @io.MemoryReader(writer => {
    write_runs(input, writer, "-", 4294967294L, false, None, SevenBit)
  })
  defer output.close()
  assert_eq(output.read_all(), b"")
}

///|
test "strings formats requested radix" {
  assert_eq(radix_string(10, 2), "1010")
  assert_eq(radix_string(10, 8), "12")
  assert_eq(radix_string(10, 16), "a")
  assert_eq(radix_string(4294967296, 16), "100000000")
}

///|
async test "wide code units span reads and offsets retain the original byte position" {
  for
    (encoding, width, low) in [
      (Big16, 2, 1),
      (Little16, 2, 0),
      (Big32, 4, 3),
      (Little32, 4, 0),
    ] {
    let bytes = @buffer.Buffer()
    for _ in 0..<65535 {
      bytes.write_byte(b'\xff')
    }
    for byte in b"AB\nC" {
      for i in 0..<width {
        bytes.write_byte(if i == low { byte } else { 0 })
      }
    }
    for _ in 1..<width {
      bytes.write_byte(0)
    }
    assert_eq(
      scan_strings(
        bytes.to_bytes(),
        4,
        encoding~,
        whitespace=true,
        radix=Some(10),
      ),
      b"  65535 AB\nC\n",
    )
  }
}
