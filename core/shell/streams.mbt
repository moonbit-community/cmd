///|
priv struct CaptureBuffer {
  bytes : @buffer.Buffer
}

///|
fn CaptureBuffer::new() -> CaptureBuffer {
  { bytes: @buffer.Buffer(), }
}

///|
impl @io.Writer for CaptureBuffer with fn write_once(self, data, offset~, len~) {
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
  Separate(&@io.Writer?, &@io.Writer?)
  Merged(&@io.Writer)
}

///|
fn Outputs::stdout(self : Outputs) -> &@io.Writer? {
  match self {
    Separate(out, _) => out
    Merged(writer) => Some(writer)
  }
}

///|
fn Outputs::stderr(self : Outputs) -> &@io.Writer? {
  match self {
    Separate(_, err) => err
    Merged(writer) => Some(writer)
  }
}

///|
fn output_writer(context : Context) -> &@io.Writer {
  context.outputs.stdout().unwrap_or(@stdio.stdout)
}

///|
fn error_writer(context : Context) -> &@io.Writer {
  context.outputs.stderr().unwrap_or(@stdio.stderr)
}
