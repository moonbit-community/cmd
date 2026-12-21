///|
priv struct Snapshot {
  data : @fs.File
  index : @fs.File
  size : Int64
  records : Int64
  mut page_start : Int64
  mut page : Bytes
  mut data_start : Int64
  mut data_page : Bytes
}

///|
// Strategy: csplit-page-processing
const PAGE_BYTES : Int32 = 65536

///|
const OFFSETS_PER_PAGE : Int64 = 8192L

///|
priv struct IndexPage {
  bytes : FixedArray[Byte]
  mut used : Int32
  mut entries : Int64
}

///|
fn IndexPage::push(self : IndexPage, position : Int64) -> Unit raise {
  guard self.entries < 1152921504606846975L else {
    fail("line index exceeds signed 64-bit file offsets")
  }
  guard self.used >= 0 && self.used <= self.bytes.length() - 8 else {
    fail("index page has no complete offset slot")
  }
  self.bytes.unsafe_write_uint64_le(self.used, position.reinterpret_as_uint64())
  self.used += 8
  self.entries += 1
}

///|
async fn IndexPage::flush(self : IndexPage, writer : &@io.BinaryWriter) -> Unit {
  let count = self.used
  self.used = 0
  if count > 0 {
    writer.write(self.bytes.unsafe_reinterpret_as_bytes()[:count])
  }
}

///|
// Return before the first boundary that needs another page. The caller has
// already written this input chunk, and owns the only asynchronous flush.
fn IndexPage::scan(
  self : IndexPage,
  bytes : BytesView,
  base : Int64,
  start : Int32,
  last : Int64,
) -> (Int32, Int64) raise {
  let mut position = start
  let mut boundary = last
  while position < bytes.length() {
    guard bytes[position:].find(b"\n") is Some(relative) else {
      return (bytes.length(), boundary)
    }
    let newline = position + relative
    if self.used == self.bytes.length() {
      return (newline, boundary)
    }
    position = newline + 1
    boundary = base + position.to_int64()
    self.push(boundary)
  }
  (position, boundary)
}

///|
async fn snapshot(
  reader : &@io.BinaryReader,
  data : @fs.File,
  index : @fs.File,
) -> Snapshot {
  let offsets : IndexPage = {
    bytes: FixedArray::make(PAGE_BYTES, b'\x00'),
    used: 0,
    entries: 0L,
  }
  offsets.push(0)
  let mut size = 0L
  let mut last = 0L
  let chunks = @stream.ChunkReader::new(reader, size=PAGE_BYTES)
  while chunks.read() is Some(bytes) {
    guard size <= 9223372036854775807L - bytes.length().to_int64() else {
      fail("input exceeds signed 64-bit file offsets")
    }
    data.write(bytes)
    let mut position = 0
    while position < bytes.length() {
      let (next, boundary) = offsets.scan(bytes[:], size, position, last)
      position = next
      last = boundary
      if position < bytes.length() {
        offsets.flush(index)
      }
    }
    size += bytes.length().to_int64()
  }
  if last != size {
    if offsets.used == offsets.bytes.length() {
      offsets.flush(index)
    }
    offsets.push(size)
  }
  offsets.flush(index)
  {
    data,
    index,
    size,
    records: offsets.entries - 1,
    page_start: -1,
    page: b"",
    data_start: -1,
    data_page: b"",
  }
}

///|
async fn Snapshot::offset(self : Snapshot, line : Int64) -> Int64 {
  let first = line / OFFSETS_PER_PAGE * OFFSETS_PER_PAGE
  if first != self.page_start {
    let count = (self.records + 1 - first).min(OFFSETS_PER_PAGE).to_int()
    self.page = self.index.at(first * 8).read_exactly(count * 8)
    self.page_start = first
  }
  let start = (line - first).to_int() * 8
  self.page.unsafe_read_uint64_le(start).reinterpret_as_int64()
}

///|
fn Snapshot::cached_offset(self : Snapshot, line : Int64) -> Int64? {
  let relative = line - self.page_start
  if self.page_start < 0 ||
    relative < 0 ||
    relative >= (self.page.length() / 8).to_int64() {
    return None
  }
  let start = relative.to_int() * 8
  Some(self.page.unsafe_read_uint64_le(start).reinterpret_as_int64())
}

///|
// Only records fully owned by both existing caches are eligible. No read,
// cursor advance or borrowed view survives this synchronous call.
fn Snapshot::matches_cached(
  self : Snapshot,
  line : Int64,
  matcher : (BytesView) -> Bool,
) -> Bool? {
  guard self.cached_offset(line) is Some(start) &&
    self.cached_offset(line + 1) is Some(end) else {
    return None
  }
  guard self.data_start >= 0 &&
    start >= self.data_start &&
    end <= self.data_start + self.data_page.length().to_int64() else {
    return None
  }
  let begin = (start - self.data_start).to_int()
  let stop = (end - self.data_start).to_int()
  Some(matches_record(matcher, self.data_page[begin:stop]))
}

///|
// Stay synchronous while both caches own every record. The caller resumes
// the original refill path at the first ineligible record.
fn Snapshot::search_cached(
  self : Snapshot,
  first : Int64,
  matcher : (BytesView) -> Bool,
) -> (Int64, Bool) {
  let mut line = first
  while line < self.records {
    match self.matches_cached(line, matcher) {
      Some(true) => return (line, true)
      Some(false) => line += 1
      None => break
    }
  }
  (line, false)
}

///|
async fn Snapshot::find_line(
  self : Snapshot,
  first : Int64,
  matcher : (BytesView) -> Bool,
) -> Int64? {
  for line = first; line < self.records; {
    let (next, found) = self.search_cached(line, matcher)
    if next == self.records {
      return None
    }
    if found || self.matches(next, matcher) {
      return Some(next)
    }
    continue next + 1
  }
  None
}

///|
fn matches_record(matcher : (BytesView) -> Bool, data : BytesView) -> Bool {
  matcher(data.strip_suffix(b"\n").unwrap_or(data))
}

///|
async fn Snapshot::matches(
  self : Snapshot,
  line : Int64,
  matcher : (BytesView) -> Bool,
) -> Bool {
  let start = self.offset(line)
  let end = self.offset(line + 1)
  let length = end - start
  guard length <= 2147483647L else {
    fail("regular-expression line exceeds the supported record length")
  }
  let first = self.page_slice(start, end)
  if first.length().to_int64() == length {
    return matches_record(matcher, first)
  }
  let joined = @buffer.Buffer(capacity=length.to_int())
  joined.write_bytesview(first)
  while joined.length() < length.to_int() {
    joined.write_bytesview(
      self.page_slice(start + joined.length().to_int64(), end),
    )
  }
  matches_record(matcher, joined.to_bytes()[:])
}

///|
async fn Snapshot::page_slice(
  self : Snapshot,
  start : Int64,
  end : Int64,
) -> BytesView {
  let page_size = PAGE_BYTES.to_int64()
  let first = start / page_size * page_size
  if first != self.data_start {
    self.data_page = self.data
      .at(first)
      .read_exactly((self.size - first).min(page_size).to_int())
    self.data_start = first
  }
  self.data_page[(start - first).to_int():(end - first).min(page_size).to_int()]
}

///|
async fn Snapshot::copy(
  self : Snapshot,
  first : Int64,
  end : Int64,
  writer : &@io.BinaryWriter,
) -> Unit {
  let mut position = first
  while position < end {
    let length = (end - position).min(PAGE_BYTES.to_int64()).to_int()
    let bytes = self.data.at(position).read_exactly(length)
    writer.write(bytes)
    position += length.to_int64()
  }
}
