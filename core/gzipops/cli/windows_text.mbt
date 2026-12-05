///|
// A CR at the end of a read belongs to the next CRLF pair if the next byte is LF.
async fn read_windows_text(
  source : &@io.BinaryReader,
  sink : &@io.BinaryWriter,
) -> Unit {
  let chunks = @stream.ChunkReader::new(source)
  let converted = @buffer.Buffer()
  let mut pending_cr = false
  while chunks.read() is Some(chunk) {
    converted.reset()
    for byte in chunk {
      if pending_cr && byte != b'\n' {
        converted.write_byte(b'\r')
      }
      if byte == b'\x1a' {
        sink.write(converted.to_bytes())
        return
      }
      pending_cr = byte == b'\r'
      if !pending_cr {
        converted.write_byte(byte)
      }
    }
    sink.write(converted.to_bytes())
  }
  if pending_cr {
    sink.write(b"\r")
  }
}

///|
priv struct WindowsTextOutput {
  sink : &@io.BinaryWriter
  controller : @io.BinaryWriterController
}

///|
impl @io.BinaryWriter for WindowsTextOutput

///|
impl @io.BinaryWriterImpl for WindowsTextOutput with fn name(_) {
  "gzip text output"
}

///|
impl @io.BinaryWriterImpl for WindowsTextOutput with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryWriterImpl for WindowsTextOutput with fn flush_partial_data(self) {
  self.sink.flush_partial_data()
}

///|
impl @io.BinaryWriterImpl for WindowsTextOutput with fn raw_write_impl(
  self,
  data,
  offset~,
  len~,
) {
  let chunk = data[offset:offset + len]
  if chunk.find(b"\n") is None {
    self.sink.write(chunk)
  } else {
    let converted = @buffer.Buffer(capacity=len)
    for byte in chunk {
      if byte == b'\n' {
        converted.write_byte(b'\r')
      }
      converted.write_byte(byte)
    }
    self.sink.write(converted.to_bytes())
  }
  len
}
