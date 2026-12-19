///|
priv struct NumberOutput {
  controller : @io.BinaryWriterController
  bytes : Array[Byte]
}

///|
impl @io.BinaryWriter for NumberOutput

///|
impl @io.BinaryWriterImpl for NumberOutput with fn name(_) {
  "NumberOutput"
}

///|
impl @io.BinaryWriterImpl for NumberOutput with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryWriterImpl for NumberOutput with fn flush_partial_data(_) {
  ()
}

///|
impl @io.BinaryWriterImpl for NumberOutput with fn raw_write_impl(
  self,
  bytes,
  offset~,
  len~,
) {
  for i in offset..<(offset + len) {
    self.bytes.push(bytes[i])
  }
  len
}

///|
fn numbering(
  width~ : Int32 = 1,
  separator~ : String = ":",
  starting_number~ : Int32 = 1,
  delimiter~ : String = "\\:",
) -> Numbering {
  Numbering::new(
    All,
    All,
    All,
    delimiter,
    width~,
    separator~,
    starting_number~,
    increment=1,
    number_format="rn",
    join_blank_lines=1,
    no_renumber=false,
  )
}

///|
async test "numbering preserves sections binary bytes and an unterminated final record" {
  let reader = @io.MemoryReader(writer => {
    writer.write(b"a\n\n\\:\\:\n\xff\x00tail")
  })
  defer reader.close()
  let output : NumberOutput = {
    controller: @io.BinaryWriterController(),
    bytes: [],
  }
  numbering().process(reader, writer=output)
  assert_eq(Bytes::from_array(output.bytes), b"1:a\n2:\n\n1:\xff\x00tail\n")
}

///|
async test "numbering retains completed output before an input failure" {
  let reader = @io.MemoryReader(writer => {
    writer.write(b"one\nfragment")
    fail("injected read failure")
  })
  defer reader.close()
  let output : NumberOutput = {
    controller: @io.BinaryWriterController(),
    bytes: [],
  }
  let failed = try {
    numbering().process(reader, writer=output)
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(Bytes::from_array(output.bytes), b"1:one\n")
}

///|
priv struct PartialNumberOutput {
  controller : @io.BinaryWriterController
  bytes : Array[Byte]
  mut calls : Int32
}

///|
impl @io.BinaryWriter for PartialNumberOutput

///|
impl @io.BinaryWriterImpl for PartialNumberOutput with fn name(_) {
  "PartialNumberOutput"
}

///|
impl @io.BinaryWriterImpl for PartialNumberOutput with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryWriterImpl for PartialNumberOutput with fn flush_partial_data(_) {
  ()
}

///|
impl @io.BinaryWriterImpl for PartialNumberOutput with fn raw_write_impl(
  self,
  bytes,
  offset~,
  len~,
) {
  self.calls += 1
  if self.calls > 1 {
    fail("injected write failure")
  }
  let length = len.min(2)
  for i in offset..<(offset + length) {
    self.bytes.push(bytes[i])
  }
  length
}

///|
async test "numbering never replays bytes after a partial write failure" {
  let reader = @io.MemoryReader(writer => writer.write(b"one\ntwo\n"))
  defer reader.close()
  let output : PartialNumberOutput = {
    controller: @io.BinaryWriterController(),
    bytes: [],
    calls: 0,
  }
  assert_true(
    try {
      numbering().process(reader, writer=output)
      false
    } catch {
      _ => true
    },
  )
  assert_eq(Bytes::from_array(output.bytes), b"1:")
  assert_eq(output.calls, 2)
}

///|
async test "numbering batches preserve blank grouping section resets and signed formatting" {
  let reader = @io.MemoryReader(writer => {
    writer.write(b"a\n\n")
    writer.write(b"\n\\:\\:\\:\nh\n\\:\nf\n\\:\\:\nb")
  })
  defer reader.close()
  let output : NumberOutput = {
    controller: @io.BinaryWriterController(),
    bytes: [],
  }
  let state = Numbering::new(
    All,
    All,
    Never,
    "\\:",
    width=3,
    separator="|",
    starting_number=-2,
    increment=1,
    number_format="rz",
    join_blank_lines=2,
    no_renumber=false,
  )
  state.process(reader, writer=output)
  assert_eq(
    Bytes::from_array(output.bytes),
    b"-02|a\n    \n-01|\n\n-02|h\n\n    f\n\n-02|b\n",
  )
  assert_eq(state.number, -1)
}

///|
async test "numbering does not advance a declined oversized record after write failure" {
  let reader = @io.MemoryReader(writer => writer.write(Bytes::make(65537, b'x')))
  defer reader.close()
  let output : PartialNumberOutput = {
    controller: @io.BinaryWriterController(),
    bytes: [],
    calls: 0,
  }
  let state = numbering(starting_number=10, delimiter="")
  assert_true(
    try {
      state.process(reader, writer=output)
      false
    } catch {
      _ => true
    },
  )
  assert_eq(Bytes::from_array(output.bytes), b"10")
  assert_eq(output.calls, 2)
  assert_eq(state.number, 10)
}

///|
async test "numbering empty input does not allocate a requested number field" {
  let reader = @io.MemoryReader(_ => ())
  defer reader.close()
  let output : NumberOutput = {
    controller: @io.BinaryWriterController(),
    bytes: [],
  }
  numbering(width=2147483647, separator="", delimiter="").process(
    reader,
    writer=output,
  )
  assert_eq(Bytes::from_array(output.bytes), b"")
}
