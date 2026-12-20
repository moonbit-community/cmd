///|
priv struct CaptureBuffer {
  controller : @io.BinaryWriterController
  bytes : @buffer.Buffer
}

///|
fn CaptureBuffer::new() -> CaptureBuffer {
  { controller: @io.BinaryWriterController(), bytes: @buffer.Buffer(), }
}

///|
impl @io.BinaryWriter for CaptureBuffer

///|
impl @io.BinaryWriterImpl for CaptureBuffer with fn name(_) {
  "CaptureBuffer"
}

///|
impl @io.BinaryWriterImpl for CaptureBuffer with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryWriterImpl for CaptureBuffer with fn flush_partial_data(_) {
  ()
}

///|
impl @io.BinaryWriterImpl for CaptureBuffer with fn raw_write_impl(
  self,
  data,
  offset~,
  len~,
) {
  self.bytes.write_bytesview(data[offset:offset + len])
  len
}

///|
fn CaptureBuffer::text(self : CaptureBuffer) -> String raise ShellError {
  @utf8.decode(self.bytes.to_bytes()) catch {
    _ => raise ShellError("command substitution output is not valid UTF-8")
  }
}

///|
/// A descriptor copy snapshots its source. Merged streams use a single
/// child pipe so stdout and stderr retain their write order.
priv enum Outputs {
  Separate(&@io.BinaryWriter?, &@io.BinaryWriter?)
  Merged(&@io.BinaryWriter)
}

///|
fn Outputs::stdout(self : Outputs) -> &@io.BinaryWriter? {
  match self {
    Separate(out, _) => out
    Merged(writer) => Some(writer)
  }
}

///|
fn Outputs::stderr(self : Outputs) -> &@io.BinaryWriter? {
  match self {
    Separate(_, err) => err
    Merged(writer) => Some(writer)
  }
}

///|
fn output_writer(context : Context) -> &@io.BinaryWriter {
  context.outputs.stdout().unwrap_or(@stdio.stdout)
}

///|
fn error_writer(context : Context) -> &@io.BinaryWriter {
  context.outputs.stderr().unwrap_or(@stdio.stderr)
}
