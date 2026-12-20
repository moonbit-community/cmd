///|
priv suberror TransferFailure {
  TransferFailure
}

///|
priv struct FailingTransferWriter {
  mut calls : Int32
  bytes : Array[Byte]
  os_error : Bool
}

///|
fn FailingTransferWriter::writer(
  self : FailingTransferWriter,
) -> &@io.BinaryWriter {
  @stream.sink("transfer", data => {
    self.calls += 1
    if !data.is_empty() {
      self.bytes.push(data[0])
    }
    if self.os_error {
      raise @os_error.OsError::from_errno(5, context="injected output write")
    }
    raise TransferFailure
  })
}

///|
async test "real external child output failures propagate without replay or later commands" {
  let root = @fs.tmpdir(prefix="cmd-sh-child-io-")
  defer @fs.remove(root, recursive=true)
  for
    (name, command, failure_channel, os_error) in [
      ("stdout", "moon --version", 1, false),
      ("stderr", "moon --invalid-cmd-shell-io-probe", 2, false),
      ("merged", "moon --version 2>&1", 1, false),
      ("typed-os-error", "moon --version", 1, true),
    ] {
    let failure : FailingTransferWriter = { calls: 0, bytes: [], os_error, }
    let other = CaptureBuffer::new()
    let failing_writer = failure.writer()
    let other_writer : &@io.BinaryWriter = other
    let output = if failure_channel == 1 {
      failing_writer
    } else {
      other_writer
    }
    let error = if failure_channel == 2 { failing_writer } else { other_writer }
    let session = Session::new(cwd=root, output~, error~)
    try session.feed(command + "; printf wrong > " + name) catch {
      @io.WriterError::TransportError(TransferFailure, ..) =>
        assert_false(os_error)
      @io.WriterError::TransportError(
        @os_error.OsError(_, raw_code=code, context~),
        ..
      ) => {
        assert_true(os_error)
        assert_eq(code, 5)
        assert_eq(context, "injected output write")
      }
      error => raise error
    } noraise {
      _ => fail("output failure became an ordinary shell exit status")
    }
    assert_eq(failure.calls, 1)
    assert_eq(failure.bytes.length(), 1)
    assert_false(@fs.exists(root + "/" + name))
  }
}

///|
async test "command substitution preserves a nonlanguage diagnostic write failure" {
  let root = @fs.tmpdir(prefix="cmd-sh-substitution-io-")
  defer @fs.remove(root, recursive=true)
  let failure : FailingTransferWriter = {
    calls: 0,
    bytes: [],
    os_error: false,
  }
  let output = CaptureBuffer::new()
  let session = Session::new(cwd=root, output~, error=failure.writer())
  try session.feed("VALUE=$(printf err >&2); printf wrong > marker") catch {
    @io.WriterError::TransportError(TransferFailure, ..) => ()
    error => raise error
  } noraise {
    _ => fail("substitution relabeled an I/O failure as a shell language error")
  }
  assert_eq(failure.calls, 1)
  assert_eq(failure.bytes.length(), 1)
  assert_eq(output.bytes.length(), 0)
  assert_false(@fs.exists(root + "/marker"))
}
