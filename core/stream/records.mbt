///|
/// A record view owns a reference to immutable input storage. It remains valid
/// after the reader advances. Only records spanning reads require a copy.
pub(all) struct RecordView {
  data : BytesView
  terminated : Bool
}

///|
/// Complete records from one read, consumed synchronously with `next`.
struct RecordBatch {
  mut first : RecordView?
  data : BytesView
  delimiter : Bytes
  mut offset : Int32
}

///|
#inline
pub fn RecordBatch::next(self : RecordBatch) -> RecordView? {
  if self.first is Some(record) {
    self.first = None
    return Some(record)
  }
  guard self.offset < self.data.length() else { return None }
  let start = self.offset
  let end = self.advance()
  Some({ data: self.data[start:end], terminated: true, })
}

///|
// The remaining nonempty span ends in a delimiter.
#inline
fn RecordBatch::advance(self : RecordBatch) -> Int32 {
  let start = self.offset
  let end = start + self.data[start:].find(self.delimiter).unwrap()
  self.offset = end + 1
  end
}

///|
/// Visit records without allocating a `RecordView` and optional result for each
/// record. Return true when exhausted, or false after consuming the record whose
/// visitor returned false. Resume with the same batch after flushing output.
#inline
pub fn RecordBatch::each_while(
  self : RecordBatch,
  visitor : (BytesView, Bool) -> Bool,
) -> Bool {
  if self.first is Some(record) {
    self.first = None
    if !visitor(record.data, record.terminated) {
      return false
    }
  }
  while self.offset < self.data.length() {
    let start = self.offset
    let end = self.advance()
    if !visitor(self.data[start:end], true) {
      return false
    }
  }
  true
}

///|
const RECORD_CHUNK_SIZE : Int32 = 1024 * 1024

///|
struct RecordReader {
  read : async () -> Bytes?
  delimiter : Bytes
  pending : @buffer.Buffer
  mut eof : Bool
}

///|
pub fn RecordReader::from_binary(
  reader : &@binary.BinaryReader,
  delimiter~ : Byte = b'\n',
) -> RecordReader {
  let chunks = ChunkReader::new(reader, size=RECORD_CHUNK_SIZE)
  RecordReader::with_source(() => chunks.read(), delimiter)
}

///|
fn RecordReader::with_source(
  read : async () -> Bytes?,
  delimiter : Byte,
) -> RecordReader {
  {
    read,
    delimiter: Bytes::from_array([delimiter]),
    pending: @buffer.Buffer(),
    eof: false,
  }
}

///|
/// Return all complete records available in a read before requesting more input.
/// EOF emits a nonempty final fragment once. A read error leaves that fragment
/// unreported, matching `LineScanner`; previously returned views stay valid.
pub async fn RecordReader::next_batch(self : RecordReader) -> RecordBatch? {
  while !self.eof {
    guard (self.read)() is Some(chunk) else {
      self.eof = true
      if self.pending.is_empty() {
        return None
      }
      return Some({
        first: Some({ data: take_bytes(self.pending)[:], terminated: false, }),
        data: b""[:],
        delimiter: self.delimiter,
        offset: 0,
      })
    }
    guard chunk.rev_find(self.delimiter) is Some(last) else {
      self.pending.write_bytesview(chunk)
      continue
    }
    let mut start = 0
    let first = if self.pending.is_empty() {
      None
    } else {
      let end = chunk.find(self.delimiter).unwrap()
      self.pending.write_bytesview(chunk[:end])
      start = end + 1
      Some(RecordView::{ data: take_bytes(self.pending)[:], terminated: true, })
    }
    self.pending.write_bytesview(chunk[last + 1:])
    return Some({
      first,
      data: chunk[start:last + 1],
      delimiter: self.delimiter,
      offset: 0,
    })
  }
  None
}
