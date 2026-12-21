///|
priv suberror LayoutError {
  LayoutError(String)
}

///|
priv suberror InputError {
  InputError(String)
}

///|
fn input_error_message(error : Error) -> String {
  match @stream.transport_cause(error) {
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    // Linux and macOS both use errno 21 for EISDIR.
    @os_error.OsError(_, raw_code=21, ..) if !@platform.is_windows() =>
      "Is a directory"
    cause => cause.to_string()
  }
}

///|
priv struct PageCache {
  file : @fs.File
  page_size : Int32
  pages : Array[(Int64, Bytes)]
  mut capacity : Int32
  mut next_page : Int32
}

///|
async fn PageCache::get(self : PageCache, page : Int64, size : Int64) -> Bytes {
  if self.peek(page) is Some(bytes) {
    return bytes
  }
  let position = page * self.page_size.to_int64()
  let length = (size - position).min(self.page_size.to_int64()).to_int()
  let bytes = self.file.at(position).read_exactly(length)
  if self.pages.length() < self.capacity {
    self.pages.push((page, bytes))
  } else {
    self.pages[self.next_page] = (page, bytes)
    self.next_page = (self.next_page + 1) % self.capacity
  }
  bytes
}

///|
fn PageCache::peek(self : PageCache, page : Int64) -> Bytes? {
  for cached in self.pages {
    if cached.0 == page {
      return Some(cached.1)
    }
  }
  None
}

///|
priv struct Snapshot {
  data : PageCache
  index : PageCache
  data_writer : @stream.BlockWriter
  index_writer : @stream.BlockWriter
  table : Bool
  keep_empty : Bool
  required_names : Int32?
  profile : @textwidth.Profile
  separator : @layout.Separator
  widths : Array[Int32]
  field_plans : Map[Int64, Bytes]
  mut field_plan_bytes : Int32
  mut records : Int64
  mut size : Int64
  mut longest : Int32
}

///|
async fn with_snapshot(
  table~ : Bool,
  separator~ : String?,
  action : async (Snapshot) -> Bool,
  profile~ : @textwidth.Profile = CBytes,
  limit~ : Int32 = 0,
  keep_empty~ : Bool = false,
  required_names? : Int32,
) -> Bool {
  let directory = @tempio.Directory::new(prefix="cli-column-")
  defer directory.close()
  let root = directory.path()
  let data = @fs.open(
    root + "/records",
    mode=ReadWrite,
    create_mode=CreateNew,
    permission=0o600,
  )
  defer data.close()
  let index = @fs.open(
    root + "/index",
    mode=ReadWrite,
    create_mode=CreateNew,
    permission=0o600,
  )
  defer index.close()
  action({
    data: {
      file: data,
      page_size: SPOOL_BATCH_BYTES,
      pages: [],
      capacity: 16,
      next_page: 0,
    },
    index: {
      file: index,
      page_size: (INDEX_PAGE_RECORDS * INDEX_ENTRY_BYTES).to_int(),
      pages: [],
      capacity: 16,
      next_page: 0,
    },
    data_writer: @stream.BlockWriter::from_binary(data),
    index_writer: @stream.BlockWriter::from_binary(index),
    table,
    keep_empty,
    required_names,
    profile,
    separator: @layout.Separator::new(separator, profile~, limit~),
    widths: [],
    field_plans: Map([]),
    field_plan_bytes: 0,
    records: 0,
    size: 0,
    longest: 0,
  })
}

///|
const INDEX_ENTRY_BYTES : Int64 = 16L

///|
const INDEX_PAGE_RECORDS : Int64 = 256L

///|
/// Both readers use an exact page read and a slot for an existing record.
fn index_entry(page : Bytes, record : Int64) -> (Int64, Int64) {
  let offset = (record % INDEX_PAGE_RECORDS * INDEX_ENTRY_BYTES).to_int()
  (
    page.unsafe_read_uint64_le(offset).reinterpret_as_int64(),
    page.unsafe_read_uint64_le(offset + 8).reinterpret_as_int64(),
  )
}

///|
async fn Snapshot::consume(self : Snapshot, input : &@io.BinaryReader) -> Unit {
  let scanner = @stream.RecordReader::from_binary(input)
  let pending = SpoolBatch::new()
  for ;; {
    let records = scanner.next_batch() catch {
      err => raise InputError(input_error_message(err))
    }
    guard records is Some(records) else { break }
    while !self.stage_records(records, pending) {
      pending.flush(self.data_writer, self.index_writer)
    }
    // Commit complete records before the next read can fail.
    pending.flush(self.data_writer, self.index_writer)
  }
}

///|
async fn Snapshot::finish(self : Snapshot) -> Unit {
  self.data_writer.flush()
  self.index_writer.flush()
}

///|
async fn Snapshot::record_bytes(self : Snapshot, record : Int64) -> BytesView {
  // Grid rendering grows this bounded cache for its interleaved cursors,
  // without retaining an offset entry for every input record.
  let bytes = self.index.get(
    record / INDEX_PAGE_RECORDS,
    self.records * INDEX_ENTRY_BYTES,
  )
  let (position, size) = index_entry(bytes, record)
  let length = size.to_int()
  if length == 0 {
    return b""[:]
  }
  let first = self.data.get(
    position / self.data.page_size.to_int64(),
    self.size,
  )
  let start = (position % self.data.page_size.to_int64()).to_int()
  if length <= first.length() - start {
    return first[start:start + length]
  }
  let line = Buffer(capacity=length)
  line.write_bytesview(first[start:])
  for copied = first.length() - start; copied < length; {
    let offset = position + copied.to_int64()
    let bytes = self.data.get(
      offset / self.data.page_size.to_int64(),
      self.size,
    )
    let count = (length - copied).min(bytes.length())
    line.write_bytesview(bytes[:count])
    continue copied + count
  }
  line.to_bytes()[:]
}

///|
fn Snapshot::cached_record_bytes(self : Snapshot, record : Int64) -> BytesView? {
  guard self.index.peek(record / INDEX_PAGE_RECORDS) is Some(entry) else {
    return None
  }
  let (position, size) = index_entry(entry, record)
  let length = size.to_int()
  if length == 0 {
    return Some(b""[:])
  }
  guard self.data.peek(position / self.data.page_size.to_int64()) is Some(bytes) else {
    return None
  }
  let start = (position % self.data.page_size.to_int64()).to_int()
  guard length <= bytes.length() - start else { return None }
  Some(bytes[start:start + length])
}

///|
async fn Snapshot::render_grid(
  self : Snapshot,
  output : &@io.BinaryWriter,
  width : Int32,
  fill_rows : Bool,
) -> Unit {
  if self.records == 0 {
    return
  }
  let (stride, columns, rows) = @layout.grid_shape(
    self.records,
    self.longest,
    width,
  )
  let capacity = columns.max(16).min(256).to_int()
  self.data.capacity = capacity
  self.index.capacity = capacity
  for row = 0L; row < rows; row = row + 1 {
    let mut position : Int64 = 0
    let mut end_column = stride
    for column = 0L; column < columns; column = column + 1 {
      let index = if fill_rows {
        row * columns + column
      } else {
        row + column * rows
      }
      if index >= self.records {
        break
      }
      if column > 0 {
        while (position / 8 + 1) * 8 <= end_column {
          output.write(b"\t")
          position = (position / 8 + 1) * 8
        }
        end_column += stride
      }
      let data = self.record_bytes(index)
      output.write(data)
      if column + 1 < columns {
        position += @layout.display_width(
          @utf8.decode(data),
          profile=self.profile,
        ).to_int64()
      }
    }
    output.write(b"\n")
  }
}

///|
async fn run_layout(
  paths : Array[String],
  settings : Settings,
  profile~ : @textwidth.Profile,
) -> Bool {
  let table = settings.mode is (Table | JsonTable)
  let json_name = if settings.mode is JsonTable {
    Some(settings.table_name.unwrap_or("table"))
  } else {
    None
  }
  let required_names = if settings.mode is JsonTable &&
    !(settings.table.hide is Some(hide) && hide.includes_unnamed()) {
    Some(settings.table.definitions.unwrap().count())
  } else {
    None
  }
  with_snapshot(
    table~,
    separator=settings.separator,
    profile~,
    keep_empty=settings.keep_empty,
    limit=settings.limit,
    required_names?,
    snapshot => {
      let mut failed = false
      if paths.is_empty() {
        snapshot.consume(@stdio.stdin)
      } else {
        for path in paths {
          // util-linux treats '-' as a filename; omitted operands select stdin.
          let file = @fs.open(path, mode=ReadOnly) catch {
            err => {
              @stdio.stderr.text.write(
                "column: \{path}: \{input_error_message(err)}\n",
              )
              failed = true
              continue
            }
          }
          defer file.close()
          snapshot.consume(file)
        }
      }
      snapshot.finish()
      let output = @io.BufferedWriter(@stdio.stdout, size=65536)
      if table && snapshot.records > 0 {
        // util-linux uses the table printer status once there are rows to print.
        failed = !snapshot.render_table(
          output,
          settings.output_separator,
          options=settings.table,
          width=settings.width,
          json_name?,
          header_interval=if settings.repeat_header && settings.width > 0 {
            terminal_dimension("LINES", 24)
          } else {
            0
          },
        )
      } else if !table {
        snapshot.render_grid(output, settings.width, settings.mode is Rows)
      }
      output.flush()
      failed
    },
  )
}
