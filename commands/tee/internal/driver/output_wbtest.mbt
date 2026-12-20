///|
async test "classifies real public pipe errors separately from regular file errors" {
  let (read, write) = @process.write_to_process()
  defer write.close()
  read.close()
  try write.write(b"x") catch {
    error =>
      if !pipe_error(error) {
        let code = match @stream.transport_cause(error) {
          @os_error.OsError(_, raw_code=code, ..) => code
          _ => -1
        }
        fail(
          "unclassified public pipe error: code=\{code}, \{@stream.transport_cause(error)}",
        )
      }
  } noraise {
    _ => fail("closed pipe write must fail")
  }
  let root = @fs.tmpdir(prefix="mooncmd-tee-errors")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  @fs.write_binary(root + "/file", b"kept")
  let file = @fs.open(root + "/file", mode=ReadOnly)
  defer file.close()
  try file.write(b"x") catch {
    error => assert_false(pipe_error(error))
  } noraise {
    _ => fail("readonly file must reject writes")
  }
  let directory = root + "/directory"
  @fs.mkdir(directory)
  try @fsops.open_output(directory, CreateOrTruncate) catch {
    error => assert_eq(open_error_text(directory, error), "Is a directory")
  } noraise {
    file => {
      file.close()
      fail("directory output must be rejected")
    }
  }
}

///|
async test "error modes preserve later sinks after a closed output pipe" {
  let root = @fs.tmpdir(prefix="mooncmd-tee-modes")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  for
    (mode, expected_status, expected) in [
      (Traditional, 2, b""),
      (Warn, 1, b"abc"),
      (WarnNoPipe, 0, b"abc"),
      (Exit, 1, b""),
      (ExitNoPipe, 0, b"abc"),
    ] {
    let (read, broken) = @process.write_to_process()
    read.close()
    let output = @fs.open(
      root + "/sink",
      mode=WriteOnly,
      create_mode=CreateOrTruncate,
    )
    let input = @io.MemoryReader(writer => writer.write(b"abc"))
    let status = transfer(
      input,
      [
        { name: "standard output", writer: broken, active: true, },
        { name: "sink", writer: output, active: true, },
      ],
      mode,
    )
    input.close()
    broken.close()
    output.close()
    assert_eq(status, expected_status)
    assert_eq(@fs.read_binary(root + "/sink"), expected)
  }
  @fs.write_binary(root + "/readonly", b"kept")
  for
    (mode, expected) in [
      (Traditional, b"abc"),
      (Warn, b"abc"),
      (WarnNoPipe, b"abc"),
      (Exit, b""),
      (ExitNoPipe, b""),
    ] {
    let protected_file = @fs.open(root + "/readonly", mode=ReadOnly)
    let output = @fs.open(
      root + "/sink",
      mode=WriteOnly,
      create_mode=CreateOrTruncate,
    )
    let input = @io.MemoryReader(writer => writer.write(b"abc"))
    let status = transfer(
      input,
      [
        { name: "readonly", writer: protected_file, active: true, },
        { name: "sink", writer: output, active: true, },
      ],
      mode,
    )
    input.close()
    protected_file.close()
    output.close()
    assert_eq(status, 1)
    assert_eq(@fs.read_binary(root + "/sink"), expected)
    assert_eq(@fs.read_binary(root + "/readonly"), b"kept")
  }
}
