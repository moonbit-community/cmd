///|
priv enum Repetition {
  Verbose
  First
  Last(BytesView)
  Repeated(BytesView)
}

///|
/// Fixed-width dump rows span input files. The offset includes skipped
/// bytes and counts only complete rows until finish emits the tail.
pub struct Rows {
  width : Int32
  mut skip : Int64
  mut remaining : Int64?
  mut offset : Int64
  priv pending : @buffer.Buffer
  priv mut previous : Repetition
}

///|
pub fn Rows::new(
  width : Int32,
  skip~ : Int64,
  remaining~ : Int64?,
  verbose~ : Bool,
) -> Rows {
  {
    width: width.max(1),
    skip,
    remaining,
    offset: 0,
    pending: @buffer.Buffer(),
    previous: if verbose {
      Verbose
    } else {
      First
    },
  }
}

///|
fn Rows::take_pending(self : Rows) -> Bytes {
  let bytes = self.pending.to_bytes()
  self.pending.reset()
  bytes
}

///|
fn Rows::row(
  self : Rows,
  data : BytesView,
  output : @buffer.Buffer,
  render : (@buffer.Buffer, BytesView, Int64) -> Unit,
) -> Unit {
  match self.previous {
    Last(last) if last == data => {
      output.write_bytesview(b"*\n")
      self.previous = Repeated(last)
    }
    Repeated(last) if last == data => ()
    Verbose => render(output, data, self.offset)
    _ => {
      self.previous = Last(data)
      render(output, data, self.offset)
    }
  }
  self.offset += self.width.to_int64()
}

///|
/// Input views must remain immutable. Only a row spanning chunks needs
/// assembly, and at most one previous row is retained for squeezing.
pub fn Rows::feed(
  self : Rows,
  chunk : BytesView,
  render : (@buffer.Buffer, BytesView, Int64) -> Unit,
) -> Bytes {
  let skipped = self.skip.min(chunk.length().to_int64())
  self.skip -= skipped
  self.offset += skipped
  let mut start = skipped.to_int()
  let end = match self.remaining {
    None => chunk.length()
    Some(left) => {
      let take = left.min((chunk.length() - start).to_int64())
      self.remaining = Some(left - take)
      start + take.to_int()
    }
  }
  if start == end {
    return b""
  }
  let output = @buffer.Buffer()
  if !self.pending.is_empty() {
    let stop = start + (self.width - self.pending.length()).min(end - start)
    self.pending.write_bytesview(chunk[start:stop])
    start = stop
    if self.pending.length() == self.width {
      self.row(self.take_pending()[:], output, render)
    }
  }
  while end - start >= self.width {
    self.row(chunk[start:start + self.width], output, render)
    start += self.width
  }
  if start < end {
    self.pending.write_bytesview(chunk[start:end])
  }
  output.to_bytes()
}

///|
pub async fn Rows::read(
  self : Rows,
  reader : &@io.BinaryReader,
  writer : &@io.BinaryWriter,
  render : (@buffer.Buffer, BytesView, Int64) -> Unit,
) -> Unit {
  let capacity = @stream.chunk_size.to_int64()
  while self.skip > 0L || self.remaining != Some(0L) {
    let limit = match self.remaining {
      Some(n) =>
        (self.skip.min(capacity) + n.min(capacity)).min(capacity).to_int()
      None => @stream.chunk_size
    }
    let buffer = FixedArray::make(limit, b'\x00')
    let count = reader.read_into(buffer.mut_view())
    if count == 0 {
      break
    }
    let output = self.feed(buffer.unsafe_reinterpret_as_bytes()[:count], render)
    if !output.is_empty() {
      writer.write(output)
    }
  }
}

///|
/// Finish once after all sources. A partial row cannot repeat a full one.
pub fn Rows::finish(
  self : Rows,
  render : (@buffer.Buffer, BytesView, Int64) -> Unit,
) -> Bytes {
  if self.pending.is_empty() {
    return b""
  }
  let data = self.take_pending()
  let output = @buffer.Buffer()
  render(output, data[:], self.offset)
  self.offset += data.length().to_int64()
  output.to_bytes()
}
