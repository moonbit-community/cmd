///|
test "gzip command line levels override defaults until the option terminator" {
  assert_eq(parse_options("gzip", [], None, posix=false).level, 6)
  for level in 1..<=9 {
    let parsed = parse_options(
      "gzip",
      ["-" + level.to_string()],
      None,
      posix=false,
    )
    assert_eq(parsed.level, level)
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
    assert_eq(
      parse_options("gzip", args, Some("-3"), posix=false).level,
      expected,
    )
  }
  let parsed = parse_options(
    "gzip",
    ["--", "-9", "--best", "--2", "-"],
    Some("-d -S -2 --fast"),
    posix=false,
  )
  assert_true(parsed.action is Compress)
  assert_eq(parsed.level, 1)
  assert_eq(parsed.operands, ["-9", "--best", "--2", "-"])
  let parsed = parse_options(
    "gzip",
    ["-d19", "--fast", "-t", "input.gz"],
    None,
    posix=false,
  )
  assert_true(parsed.action is Test)
  assert_eq(parsed.level, 1)
  assert_eq(parsed.operands, ["input.gz"])
}

///|
test "gzip aliases select the destination and listing takes precedence over testing" {
  for command in ["gzip", "gunzip", "zcat"] {
    let parsed = parse_options(command, [], None, posix=false)
    assert_eq(parsed.action is Compress, command == "gzip")
    assert_eq(parsed.stdout, command == "zcat")
    for flags in ["-ltd", "-dtl", "-tld"] {
      let parsed = parse_options(command, [flags], None, posix=false)
      assert_true(parsed.action is List)
    }
  }
}

///|
test "gzip level parsing rejects zero and unsupported long numeric forms" {
  for arg in ["-0", "-90", "--0", "--1", "--2", "--2=fast", "--9"] {
    try parse_options("gzip", [arg], None, posix=false) catch {
      CliError(kind=UnknownOption, ..) => ()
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
