///|
priv enum Dump {
  Rows(@dump.Rows, (@buffer.Buffer, BytesView, Int64) -> Unit)
  Strings(StringDump)
}

///|
fn Dump::done(self : Dump) -> Bool {
  match self {
    Rows(rows, _) => rows.skip == 0L && rows.remaining == Some(0L)
    Strings(strings) => strings.done()
  }
}

///|
async fn Dump::read(self : Dump, reader : &@io.BinaryReader) -> Unit {
  match self {
    Rows(rows, render) => rows.read(reader, @stdio.stdout, render)
    Strings(strings) => strings.read(reader)
  }
}

///|
fn parse_count(text : String) -> Int64 raise OdError {
  @dump.parse_count(text, [
    ("b", 512L),
    ("K", 1024L),
    ("M", 1048576L),
    ("G", 1073741824L),
  ]) catch {
    Failure(message) => raise OdError(message)
  }
}
