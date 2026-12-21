///|
priv struct OutputProbe {
  controller : @io.BinaryWriterController
  bytes : Array[Byte]
  mut calls : Int32
  limit : Int32
  fail_after : Int32
}

///|
async test "synchronous output admission is atomic and retains failure state" {
  let sink = OutputProbe(2, 100)
  let output = @stream.BlockWriter::from_binary(sink, size=8)
  assert_true(output.try_write_slice(b"abc".to_fixedarray(), 0, 3))
  assert_false(output.try_write_slice(b"123456".to_fixedarray(), 0, 6))
  assert_eq(sink.calls, 0)
  output.flush()
  assert_eq(Bytes::from_array(sink.bytes), b"abc")
  let line = @stream.BlockWriter::from_binary(sink, size=8, line_buffered=true)
  assert_false(line.try_write_slice(b"line\n".to_fixedarray(), 0, 5))
  line.flush()
  assert_eq(Bytes::from_array(sink.bytes), b"abc")
  let broken = OutputProbe(2, 1)
  let output = @stream.BlockWriter::from_binary(broken, size=8)
  assert_true(output.try_write_slice(b"abcdef".to_fixedarray(), 0, 6))
  assert_true(
    try {
      output.flush()
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      ignore(output.try_write_slice(b"retry".to_fixedarray(), 0, 5))
      false
    } catch {
      _ => true
    },
  )
  output.flush()
  assert_eq(Bytes::from_array(broken.bytes), b"ab")
  assert_eq(broken.calls, 2)
}

///|
fn OutputProbe::OutputProbe(limit : Int32, fail_after : Int32) -> OutputProbe {
  {
    controller: @io.BinaryWriterController(),
    bytes: [],
    calls: 0,
    limit,
    fail_after,
  }
}

///|
impl @io.BinaryWriter for OutputProbe

///|
impl @io.BinaryWriterImpl for OutputProbe with fn name(_) {
  "OutputProbe"
}

///|
impl @io.BinaryWriterImpl for OutputProbe with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryWriterImpl for OutputProbe with fn flush_partial_data(_) {
  ()
}

///|
impl @io.BinaryWriterImpl for OutputProbe with fn raw_write_impl(
  self,
  bytes,
  offset~,
  len~,
) {
  self.calls += 1
  if self.calls > self.fail_after {
    fail("injected output failure")
  }
  let count = len.min(self.limit)
  for index in offset..<(offset + count) {
    self.bytes.push(bytes[index])
  }
  count
}

///|
async test "shared output preserves slices, partial writes and line buffering" {
  let sink = OutputProbe(3, 100)
  let output = @stream.BlockWriter::from_binary(
    sink,
    size=8,
    line_buffered=true,
  )
  output.write_bytes(b"a")
  assert_eq(sink.calls, 0)
  output.write_slice([b'x', b'b', b'\n', b'y'], 1, 3)
  assert_eq(Bytes::from_array(sink.bytes), b"ab\n")
  output.write_bytes(b"0123456789")
  output.write_bytes(b"tail")
  output.flush()
  output.flush()
  assert_eq(Bytes::from_array(sink.bytes), b"ab\n0123456789tail")
}

///|
async test "failed shared output never replays a partially written prefix" {
  let sink = OutputProbe(2, 1)
  let output = @stream.BlockWriter::from_binary(sink, size=8)
  output.write_bytes(b"abcdef")
  let failed = try {
    defer @async.protect_from_cancel(() => output.flush())
    output.flush()
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(Bytes::from_array(sink.bytes), b"ab")
  assert_eq(sink.calls, 2)
  let failed = try {
    output.write_bytes(b"retry")
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(sink.calls, 2)
}

///|
priv struct ReentrantOutput {
  controller : @io.BinaryWriterController
  output : OutputProbe
  mut owner : @stream.BlockWriter?
  mut rejected : Bool
  mut flushes : Int32
}

///|
fn ReentrantOutput::ReentrantOutput() -> ReentrantOutput {
  {
    controller: @io.BinaryWriterController(),
    output: OutputProbe(2, 100),
    owner: None,
    rejected: false,
    flushes: 0,
  }
}

///|
async fn ReentrantOutput::try_reentry(self : ReentrantOutput) -> Unit {
  self.rejected = try {
    self.owner.unwrap().write_bytes(b"x")
    false
  } catch {
    _ => true
  }
}

///|
async test "an in-flight output block cannot be overwritten by reentrant writes" {
  let sink = ReentrantOutput()
  let output = @stream.BlockWriter::from_binary(sink, size=8)
  sink.owner = Some(output)
  output.write_bytes(b"stable")
  output.flush()
  assert_true(sink.rejected)
  assert_eq(Bytes::from_array(sink.output.bytes), b"stable")
}

///|
impl @io.BinaryWriterImpl for ReentrantOutput with fn name(_) {
  "test sink"
}

///|
impl @io.BinaryWriterImpl for ReentrantOutput with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryWriterImpl for ReentrantOutput with fn raw_write_impl(
  self,
  bytes,
  offset~,
  len~,
) {
  self.try_reentry()
  @io.BinaryWriterImpl::raw_write_impl(self.output, bytes, offset~, len~)
}

///|
impl @io.BinaryWriterImpl for ReentrantOutput with fn flush_partial_data(self) {
  self.flushes += 1
  self.try_reentry()
  fail("injected flush failure")
}

///|
impl @io.BinaryWriter for ReentrantOutput

///|
async test "forwarded binary flush excludes writes and cannot be replayed after failure" {
  let sink = ReentrantOutput()
  let output = @stream.BlockWriter::from_binary(sink, size=8)
  sink.owner = Some(output)
  let writer : &@io.BinaryWriter = output
  writer.write(b"abc")
  let failed = try {
    writer.flush_partial_data()
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_true(sink.rejected)
  assert_eq(Bytes::from_array(sink.output.bytes), b"abc")
  writer.flush_partial_data()
  assert_eq(sink.flushes, 1)
  assert_true(
    try {
      output.write_bytes(b"retry")
      false
    } catch {
      _ => true
    },
  )
}

///|
priv struct SuspendedOutput {
  controller : @io.BinaryWriterController
  calls : Ref[Int32]
}

///|
impl @io.BinaryWriter for SuspendedOutput

///|
impl @io.BinaryWriterImpl for SuspendedOutput with fn name(_) {
  "SuspendedOutput"
}

///|
impl @io.BinaryWriterImpl for SuspendedOutput with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryWriterImpl for SuspendedOutput with fn flush_partial_data(_) {
  ()
}

///|
impl @io.BinaryWriterImpl for SuspendedOutput with fn raw_write_impl(
  self,
  _,
  offset~,
  len~,
) {
  ignore(offset)
  self.calls.val += 1
  @async.sleep(10000)
  len
}

///|
async test "cancelled flush consumes its queue without a second write" {
  let sink = SuspendedOutput::{
    controller: @io.BinaryWriterController(),
    calls: Ref(0),
  }
  let output = @stream.BlockWriter::from_binary(sink, size=8)
  output.write_bytes(b"pending")
  assert_true(@async.with_timeout_opt(20, () => output.flush()) is None)
  output.flush()
  assert_eq(sink.calls.val, 1)
}

///|
async test "shared output copies offset views and owns queued caller storage" {
  let sink = OutputProbe(3, 100)
  let output = @stream.BlockWriter::from_binary(sink, size=32)
  output.write_bytes(b"prefix-0123456789abcdefghi-suffix"[7:26])
  let caller : FixedArray[Byte] = [b'x', b'y', b'z']
  output.write_slice(caller, 0, 3)
  caller[0] = b'!'
  output.flush()
  assert_eq(Bytes::from_array(sink.bytes), b"0123456789abcdefghixyz")
}

///|
async test "buffered output equals concatenation across capacities and fragment kinds" {
  for size in [0, 1, 2, 8, 16, 17, 32] {
    for line_buffered in [false, true] {
      let sink = OutputProbe(3, 100000)
      let output = @stream.BlockWriter::from_binary(sink, size~, line_buffered~)
      let expected : Array[Byte] = []
      for index, length in [0, 1, 2, 15, 16, 17, 33, 129] {
        let bytes = Bytes::makei(length + 6, i => {
          ((i * 17 + index) % 256).to_byte()
        })
        let view = bytes[3:3 + length]
        if index % 2 == 0 {
          output.write_bytes(view)
        } else {
          let data = FixedArray::makei(bytes.length(), i => bytes[i])
          output.write_slice(data, 3, 3 + length)
          data.fill(b'!')
        }
        for byte in view {
          expected.push(byte)
        }
        output.write_bytes(b"\r\n\x00\xff")
        expected.append([b'\r', b'\n', b'\x00', b'\xff'])
        if index % 3 == 0 {
          output.flush()
          assert_eq(Bytes::from_array(sink.bytes), Bytes::from_array(expected))
        }
      }
      output.flush()
      assert_eq(Bytes::from_array(sink.bytes), Bytes::from_array(expected))
    }
  }
}
