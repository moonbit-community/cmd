///|
#deprecated("Use RecordReader::from_binary with a standard BinaryReader")
pub fn RecordReader::new(
  reader : &@io.Reader,
  delimiter~ : Byte = b'\n',
) -> RecordReader {
  RecordReader::with_source(() => reader.read_some(max_len=1048576), delimiter)
}

///|
/// Flush synchronous record output. Consume pending bytes before writing: a
/// failed or partially completed write must never be retried by deferred cleanup.
#deprecated("Use flush_binary with a standard BinaryWriter")
pub async fn flush_buffer(
  writer : &@io.Writer,
  buffer : @buffer.Buffer,
) -> Unit {
  if !buffer.is_empty() {
    let data = buffer.to_bytes()
    buffer.reset()
    writer.write(data)
  }
}
