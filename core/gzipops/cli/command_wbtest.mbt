///|
test "gzip compression levels default to six and follow the final option" {
  assert_eq(gzip_level(@args.parse([], compression_options())), 6)
  for level in 1..<=9 {
    assert_eq(
      gzip_level(@args.parse(["-" + level.to_string()], compression_options())),
      level,
    )
  }
  for
    (args, expected) in [
      (["-1", "-9"], 9),
      (["-9", "-1"], 1),
      (["-cn19"], 9),
      (["-cn91"], 1),
      (["--fast", "--best"], 9),
      (["--best", "--fast"], 1),
      (["-9", "--fast"], 1),
      (["--fast", "-9"], 9),
      (["--best", "-2", "-6"], 6),
    ] {
    assert_eq(gzip_level(@args.parse(args, compression_options())), expected)
  }
}

///|
test "gzip level parsing preserves option terminators and decompression flags" {
  let parsed = @args.parse(
    ["--fast", "--", "-9", "--best", "--2", "-"],
    compression_options(),
  )
  assert_eq(gzip_level(parsed), 1)
  assert_eq(parsed.operands, ["-9", "--best", "--2", "-"])
  let parsed = @args.parse(
    ["-d19", "--fast", "-t", "input.gz"],
    compression_options(),
  )
  assert_true(parsed.contains("decompress"))
  assert_true(parsed.contains("test"))
  assert_eq(gzip_level(parsed), 1)
  assert_eq(parsed.operands, ["input.gz"])
}

///|
test "gzip level parsing rejects zero and unsupported long numeric forms" {
  for arg in ["-0", "-90", "--0", "--1", "--2", "--2=fast", "--9"] {
    try @args.parse([arg], compression_options()) catch {
      @args.CliError(kind=UnknownOption, ..) => ()
      _ => fail("expected unknown level option")
    } noraise {
      _ => fail("must reject unsupported level option: " + arg)
    }
  }
}

///|
async test "Windows text input handles CRLF across reads and stops at control Z" {
  let prefix = Bytes::make(@stream.chunk_size - 1, b'a')
  let source = @io.MemoryReader(writer => {
    writer.write(prefix + b"\r")
    writer.write(b"\n\r\r\n\x00\xff\r\x1aafter")
  })
  defer source.close()
  let result = @io.MemoryReader(writer => read_windows_text(source, writer))
  defer result.close()
  assert_eq(result.read_all(), prefix + b"\n\r\n\x00\xff\r")
  let source = @io.MemoryReader(writer => writer.write(b"text\r"))
  defer source.close()
  let result = @io.MemoryReader(writer => read_windows_text(source, writer))
  defer result.close()
  assert_eq(result.read_all(), b"text\r")
}

///|
async test "Windows text output expands each LF and preserves other bytes" {
  let output = @io.MemoryReader(sink => {
    let writer : &@io.BinaryWriter = WindowsTextOutput::{
      sink,
      controller: @io.BinaryWriterController(),
    }
    writer.write(b"\x00\x1a\xff\r")
    writer.write(b"\n\r\n\n")
  })
  defer output.close()
  assert_eq(output.read_all(), b"\x00\x1a\xff\r\r\n\r\r\n\r\n")
}
