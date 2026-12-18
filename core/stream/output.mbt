///|
// Strategy: bounded-output

///|
priv enum Destination {
  Legacy(&@io.Writer)
  Binary(&@binary.BinaryWriter)
}

///|
priv enum WriteState {
  Ready
  Writing
  Failed
}

///|
/// Bounded output storage. Writes borrow private storage until completion.
/// Failure consumes the queued prefix and prevents deferred cleanup from
/// replaying bytes already accepted by the destination.
struct BlockWriter {
  writer : Destination
  controller : @binary.BinaryWriterController
  buffer : FixedArray[Byte]
  mut length : Int32
  line_buffered : Bool
  mut state : WriteState
}

///|
pub fn BlockWriter::new(
  writer : &@io.Writer,
  size~ : Int32 = chunk_size,
  line_buffered~ : Bool = false,
) -> BlockWriter {
  BlockWriter::with_destination(Legacy(writer), size, line_buffered)
}

///|
pub fn BlockWriter::from_binary(
  writer : &@binary.BinaryWriter,
  size~ : Int32 = chunk_size,
  line_buffered~ : Bool = false,
) -> BlockWriter {
  BlockWriter::with_destination(Binary(writer), size, line_buffered)
}

///|
fn BlockWriter::with_destination(
  writer : Destination,
  size : Int32,
  line_buffered : Bool,
) -> BlockWriter {
  {
    writer,
    controller: @binary.BinaryWriterController(),
    buffer: FixedArray::make(size.max(1), b'\x00'),
    length: 0,
    line_buffered,
    state: Ready,
  }
}

///|
#inline
fn BlockWriter::check_ready(self : BlockWriter) -> Unit raise {
  match self.state {
    Ready => ()
    Writing => fail("output buffer is already writing")
    Failed => fail("output buffer has failed")
  }
}

///|
// Only the I/O boundary needs in-flight state and cancellation cleanup.
// Filling private storage is synchronous and cannot suspend.
async fn BlockWriter::write_block(
  self : BlockWriter,
  bytes : BytesView,
) -> Unit {
  self.state = Writing
  errdefer {
    self.state = Failed
  }
  match self.writer {
    Legacy(writer) => writer.write(bytes)
    Binary(writer) => writer.write(bytes)
  }
  self.state = Ready
}

///|
async fn BlockWriter::drain(self : BlockWriter) -> Unit {
  if self.length > 0 {
    let length = self.length
    self.length = 0
    self.write_block(self.buffer.unsafe_reinterpret_as_bytes()[:length])
  }
}

///|
#inline
async fn BlockWriter::write_slow(self : BlockWriter, bytes : BytesView) -> Unit {
  // The synchronous admission path validated writer state before this call.
  let length = bytes.length()
  if length >= self.buffer.length() {
    self.drain()
    self.write_block(bytes)
    return
  }
  if length > self.buffer.length() - self.length {
    self.drain()
  }
  self.append_bytes(bytes)
  if self.line_buffered && bytes.find(b"\n") is Some(_) {
    self.drain()
  }
}

///|
pub async fn BlockWriter::flush(self : BlockWriter) -> Unit {
  if self.state is Failed {
    return
  }
  self.check_ready()
  self.drain()
}

///|
pub impl @io.Writer for BlockWriter with fn write_once(
  self,
  bytes,
  offset~,
  len~,
) {
  self.write_bytes(bytes[offset:offset + len])
  len
}

///|
pub extend BlockWriter with @io.Writer::{write_once, write, write_reader}

///|
impl @binary.BinaryWriterImpl for BlockWriter with fn name(_) {
  "BlockWriter"
}

///|
impl @binary.BinaryWriterImpl for BlockWriter with fn get_controller(self) {
  self.controller
}

///|
impl @binary.BinaryWriterImpl for BlockWriter with fn raw_write_impl(
  self,
  bytes,
  offset~,
  len~,
) {
  self.write_bytes(bytes[offset:offset + len])
  len
}

///|
impl @binary.BinaryWriterImpl for BlockWriter with fn flush_partial_data(self) {
  self.flush()
  if self.state is Ready && self.writer is Binary(writer) {
    self.state = Writing
    errdefer {
      self.state = Failed
    }
    writer.flush_partial_data()
    self.state = Ready
  }
}

///|
pub impl @binary.BinaryWriter for BlockWriter

///|
/// Accept a complete span without I/O. False leaves the buffer unchanged;
/// the caller may then use the ordinary async write. Failed or active writers
/// reject the operation before touching either buffer.
pub fn BlockWriter::try_write_slice(
  self : BlockWriter,
  data : FixedArray[Byte],
  start : Int32,
  end : Int32,
) -> Bool raise {
  guard start >= 0 && start <= end && end <= data.length() else {
    fail("invalid output span")
  }
  self.buffer_bytes(data.unsafe_reinterpret_as_bytes()[start:end])
}

///|
/// The caller must not mutate the input span until this call returns.
pub async fn BlockWriter::write_slice(
  self : BlockWriter,
  data : FixedArray[Byte],
  start : Int32,
  end : Int32,
) -> Unit {
  if !self.try_write_slice(data, start, end) {
    self.write_slow(data.unsafe_reinterpret_as_bytes()[start:end])
  }
}

///|
#inline
fn BlockWriter::buffer_bytes(
  self : BlockWriter,
  bytes : BytesView,
) -> Bool raise {
  self.check_ready()
  let length = bytes.length()
  if self.line_buffered ||
    length >= self.buffer.length() ||
    length > self.buffer.length() - self.length {
    return false
  }
  self.append_bytes(bytes)
  true
}

///|
pub async fn BlockWriter::write_bytes(
  self : BlockWriter,
  bytes : BytesView,
) -> Unit {
  if self.buffer_bytes(bytes) {
    return
  }
  if bytes.length() == 1 && self.length < self.buffer.length() {
    self.buffer[self.length] = bytes[0]
    self.length += 1
    if self.line_buffered && bytes[0] == b'\n' {
      self.drain()
    }
    return
  }
  self.write_slow(bytes)
}

///|
fn BlockWriter::append_bytes(self : BlockWriter, bytes : BytesView) -> Unit {
  let length = bytes.length()
  if length <= 16 {
    for index in 0..<length {
      self.buffer[self.length + index] = bytes[index]
    }
  } else {
    self.buffer.blit_from_bytesview(self.length, bytes)
  }
  self.length += length
}

///|
/// Consume pending bytes before writing so a partial write cannot be replayed.
pub async fn flush_binary(
  writer : &@binary.BinaryWriter,
  buffer : @buffer.Buffer,
) -> Unit {
  if !buffer.is_empty() {
    writer.write(take_bytes(buffer))
  }
}
