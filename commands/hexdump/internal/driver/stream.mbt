///|
priv suberror HexdumpError {
  HexdumpError(String)
}

///|
fn render_row(
  program : @format.Program,
  out : @buffer.Buffer,
  data : BytesView,
  offset : Int64,
) -> Unit {
  for entry in program.entries {
    match entry {
      Builtin(mode) =>
        out.write_string_utf8(
          @format.render_row(data[:data.length().min(16)], offset, mode),
        )
      Custom(format) =>
        out.write_bytesview(
          @format.render_custom(format, data, offset, program.block_size)[:],
        )
    }
  }
}

///|
fn parse_count(text : String) -> Int64 raise HexdumpError {
  @dump.parse_count(text, [
    ("KiB", 1024L),
    ("MiB", 1048576L),
    ("GiB", 1073741824L),
    ("KB", 1000L),
    ("MB", 1000000L),
    ("GB", 1000000000L),
    ("K", 1024L),
    ("M", 1048576L),
    ("G", 1073741824L),
    ("k", 1024L),
    ("m", 1048576L),
    ("g", 1073741824L),
    ("b", 512L),
  ]) catch {
    Failure(message) => raise HexdumpError(message)
  }
}
