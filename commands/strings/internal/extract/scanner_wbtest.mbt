///|
async fn scan_strings(
  data : Bytes,
  minimum : Int32,
  encoding~ : Encoding = SevenBit,
  whitespace~ : Bool = false,
  prefix~ : Bool = false,
  radix~ : Int32? = None,
  separator~ : String = "\n",
  section? : (Int64, Int64),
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
      section?,
    )
  })
  defer output.close()
  output.read_all()
}

///|
async test "object section offsets survive a UTF-8 sequence split between chunks" {
  let data = Bytes::make(65535, b'\x00') + b"\xe2\x82\xacABCDoutside"
  assert_eq(
    scan_strings(
      data,
      4,
      encoding=Unicode(Hex),
      radix=Some(10),
      section=(4096L, 65542L),
    ),
    b"  69631 <0xe282ac>ABCD\n",
  )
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
test "strings pads offsets without truncating large addresses" {
  assert_eq(record_prefix("-", 10, true, Some(8)), "{standard input}:      12 ")
  assert_eq(record_prefix("", 10, false, Some(10)), "     10 ")
  assert_eq(record_prefix("a", 10, true, Some(16)), "a:       a ")
  assert_eq(record_prefix("", 4294967296, false, Some(16)), "100000000 ")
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

///|
async test "multibyte Unicode characters span every possible chunk boundary" {
  for
    (prefix, address) in [
      (65535, "  65535 "),
      (65534, "  65534 "),
      (65533, "  65533 "),
    ] {
    let data = Bytes::make(prefix, 0) + b"\xf0\x9f\x98\x80\xe2\x82\xac\xc3\xa9"
    assert_eq(
      scan_strings(data, 3, encoding=Unicode(Hex), radix=Some(10)),
      @utf8.encode(address + "<0xf09f9880><0xe282ac><0xc3a9>\n"),
    )
  }
}

///|
async test "truncated Unicode sequences end a run only after its minimum" {
  assert_eq(
    scan_strings(
      b"A\xc3\xa9\xf0\x90\x80",
      2,
      encoding=Unicode(Escape(highlight=false)),
    ),
    b"A\\u00e9\n",
  )
  assert_eq(scan_strings(b"A\xf0\x90\x80", 2, encoding=Unicode(Hex)), b"")
}

///|
async test "highlight styles each multibyte sequence independently" {
  assert_eq(
    scan_strings(
      b"A\xc3\xa9B\xe2\x82\xac",
      3,
      encoding=Unicode(Escape(highlight=true)),
    ),
    b"A\x1b[31;47m\\u00e9\x1b[0mB\x1b[31;47m\\u20ac\x1b[0m\n",
  )
}
