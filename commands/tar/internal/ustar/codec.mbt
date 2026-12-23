///|
const BLOCK : Int32 = 512

///|
fn field_bytes(header : BytesView, start : Int32, width : Int32) -> BytesView {
  let field = header[start:start + width]
  let end = field.find(b"\x00").unwrap_or(width)
  field[:end]
}

///|
fn text(header : BytesView, start : Int32, width : Int32) -> String raise {
  @utf8.decode(field_bytes(header, start, width), ignore_bom=false)
}

///|
fn number(field : BytesView) -> Int64 raise {
  let mut result = 0L
  let mut ended = false
  let mut digits = false
  for byte in field {
    match byte {
      b'0'..<=b'7' if !ended => {
        guard result <= 0x0fff_ffff_ffff_ffffL else {
          raise @archivefs.ArchiveError("ustar numeric overflow")
        }
        result = result * 8L + (byte.to_int() - 48).to_int64()
        digits = true
      }
      b' ' => if digits { ended = true }
      b'\x00' => ended = true
      _ => raise @archivefs.ArchiveError("invalid ustar octal field")
    }
  }
  guard digits else { raise @archivefs.ArchiveError("missing ustar number") }
  result
}

///|
fn checksum(header : BytesView) -> Int32 {
  let mut sum = 0
  for i in 0..<BLOCK {
    sum += if i >= 148 && i < 156 { 32 } else { header[i].to_int() }
  }
  sum
}

///|
pub struct Entry {
  name : String
  priv data : Data
  header_block : Int64
  first_block : Int64
  end_block : Int64
  priv header : BytesView
  priv attributes : Attributes
}

///|
priv enum Data {
  Stored(@archivefs.Content)
  Skipped(Int64)
}

///|
pub fn Entry::content(self : Entry) -> @archivefs.Content raise {
  guard self.data is Stored(content) else {
    raise @archivefs.ArchiveError("member data was not retained: " + self.name)
  }
  content
}

///|
pub(all) struct Volume {
  name : String
  block : Int64
  mtime : Int64
  pax : Bool
}

///|
pub(all) enum Record {
  Volume(Volume)
  ReadNames(Int32)
  ChangeDirectory(Int32)
  EmptyName(hard_link~ : Bool)
  RemovedPrefix(String, hard_link~ : Bool)
  Selected(Entry, String)
  OmittedDirectory(String)
  ZeroBlock(Int64)
  EndOfFile(Int64)
}

///|
pub async fn read(
  bytes : BytesView,
  ignore_zeros~ : Bool = false,
  selection? : Selection,
  validate_tail~ : Bool = true,
) -> Array[Entry] {
  let entries = []
  let _ = scan(Image(bytes), ignore_zeros~, selection?, validate_tail~, record => {
    if record is Selected(entry, _) {
      entries.push(entry)
    }
  })
  entries
}

///|
pub(all) enum Source {
  Image(BytesView)
  Listing(&@io.BinaryReader)
}

///|
async fn Source::take(
  self : Source,
  offset : Int64,
  length : Int32,
  message : String,
) -> BytesView {
  match self {
    Image(bytes) => {
      guard offset + length.to_int64() <= bytes.length().to_int64() else {
        raise @archivefs.ArchiveError(message)
      }
      bytes[offset.to_int():offset.to_int() + length]
    }
    Listing(reader) => {
      let bytes = reader.read_exactly(length) catch {
        @io.ReaderError::UnexpectedEof => raise @archivefs.ArchiveError(message)
        err => raise err
      }
      bytes[:]
    }
  }
}

///|
async fn skip(
  reader : &@io.BinaryReader,
  size : Int64,
  message : String,
) -> Unit {
  // One tar member may be larger than an Int32-sized read request.
  for left = size; left > 0L; {
    let n = left.min(1L << 30)
    reader.drop_exactly(n.to_int()) catch {
      @io.ReaderError::UnexpectedEof => raise @archivefs.ArchiveError(message)
      err => raise err
    }
    continue left - n
  }
}

///|
pub async fn scan(
  source : Source,
  ignore_zeros~ : Bool = false,
  selection? : Selection,
  validate_tail~ : Bool = true,
  pax~ : PaxOptions = defaults.pax,
  label_only~ : Bool = false,
  names? : NameOptions,
  block_numbers~ : Bool = false,
  omitted_dirs~ : Bool = false,
  stop_before_name? : Int32,
  emit : (Record) -> Unit,
) -> Int64 {
  let mut offset = 0L
  let mut count = 0
  let mut metadata = @archivefs.MAX_BYTES
  let mut remaining = @archivefs.MAX_BYTES
  fn select(entry : Entry) -> Unit raise {
    guard names is Some(options) else {
      emit(Selected(entry, entry.name))
      return
    }
    let (resolved, name) = options.resolve(entry, emit)
    remaining -= name.length()
    if resolved.attributes.link is Some(link) {
      remaining -= link.length()
    }
    guard remaining >= 0 else {
      raise @archivefs.ArchiveError("transformed names exceed archive limit")
    }
    emit(Selected(resolved, name))
  }
  let mut first_block = 0L
  let mut long_header = false
  let mut global = no_attributes
  let mut attributes = global
  while true {
    match source {
      Image(bytes) => if offset == bytes.length().to_int64() { break }
      Listing(reader) => if reader.peek() is None { break }
    }
    let block = offset / BLOCK.to_int64()
    let header = source.take(offset, BLOCK, "missing end of ustar archive")
    offset += BLOCK.to_int64()
    metadata -= BLOCK
    guard metadata >= 0 else {
      raise @archivefs.ArchiveError("tar metadata exceeds archive limit")
    }
    if header.iter().all(b => b == 0) {
      guard first_block == block else {
        raise @archivefs.ArchiveError("missing member after tar extension")
      }
      if block_numbers && !(selection is Some(s) && s.complete) {
        emit(ZeroBlock(block))
      }
      if ignore_zeros {
        first_block = block + 1
        global = no_attributes
        attributes = global
        continue
      }
      let second = source.take(offset, BLOCK, "invalid end of ustar archive")
      guard second.iter().all(b => b == 0) else {
        raise @archivefs.ArchiveError("invalid end of ustar archive")
      }
      return offset + BLOCK.to_int64()
    }
    guard number(header[148:156]) == checksum(header).to_int64() else {
      raise @archivefs.ArchiveError("ustar header checksum mismatch")
    }
    // V7 ends after the link name. It has no magic, prefix or owner names.
    let v7 = header[257:].iter().all(byte => byte == 0)
    guard v7 || header[257:262] == b"ustar" else {
      raise @archivefs.ArchiveError("unsupported tar format")
    }
    let kind = header[156]
    if block == first_block {
      long_header = kind is (b'L' | b'K')
    }
    if label_only && !(kind is (b'V' | b'g')) {
      return offset
    }
    if kind == b'V' {
      guard first_block == block else {
        raise @archivefs.ArchiveError("unexpected tar volume header")
      }
      let name = text(header, 0, 100)
      // GNU labels participate in name matching and are printed even when
      // the requested operands select only ordinary files.
      if !label_only && selection is Some(selected) {
        ignore(selected.select(name))
      }
      let mtime = if label_only { 0L } else { number(header[136:148]) }
      emit(Volume({ name, block, mtime, pax: false, }))
      if label_only || (!validate_tail && selection is Some(s) && s.complete) {
        return offset
      }
      first_block = block + 1
      continue
    }
    let extension = kind is (b'L' | b'K' | b'x' | b'g')
    // A fixed-width fallback name may end partway through a UTF-8 character.
    let name = if extension {
      "tar extension"
    } else if attributes.path is Some(path) {
      path
    } else {
      let suffix = text(header, 0, 100)
      let prefix = if !v7 && header[262] == 0 {
        text(header, 345, 155)
      } else {
        ""
      }
      if prefix == "" {
        suffix
      } else {
        prefix + "/" + suffix
      }
    }
    let size = if !extension && attributes.size is Some(value) {
      value
    } else {
      number(header[124:136])
    }
    let padding = (BLOCK - (size % BLOCK.to_int64()).to_int()) % BLOCK
    let truncated = "truncated ustar entry: " + name
    guard size >= 0L &&
      size <= 0x7fffffffffffffffL - offset - padding.to_int64() else {
      raise @archivefs.ArchiveError(truncated)
    }
    if extension {
      guard size <= metadata.to_int64() else {
        raise @archivefs.ArchiveError("tar metadata exceeds archive limit")
      }
      metadata -= size.to_int()
    }
    let payload = match source {
      Listing(reader) if !extension => {
        skip(reader, size, truncated)
        None
      }
      Image(bytes) if size > bytes.length().to_int64() - offset =>
        raise @archivefs.ArchiveError(truncated)
      _ => Some(source.take(offset, size.to_int(), truncated))
    }
    offset += size + padding.to_int64()
    match source {
      Listing(reader) =>
        skip(reader, padding.to_int64(), "truncated ustar padding")
      Image(bytes) if offset > bytes.length().to_int64() =>
        raise @archivefs.ArchiveError("truncated ustar padding")
      _ => ()
    }
    if extension {
      let payload = payload.unwrap()
      match kind {
        b'L' => attributes = { ..attributes, path: Some(long_name(payload)), }
        b'K' => attributes = { ..attributes, link: Some(long_name(payload)), }
        b'x' => attributes = pax.decode(payload, attributes)
        _ => {
          guard first_block == block else {
            raise @archivefs.ArchiveError("unexpected global PAX header")
          }
          global = pax.decode(payload, global, global=true)
          if global.label is Some(name) {
            emit(
              Volume({ name, block, mtime: number(header[136:148]), pax: true, }),
            )
            global = { ..global, label: None, }
          }
          if label_only {
            return offset
          }
          attributes = global
          first_block = offset / BLOCK.to_int64()
        }
      }
      continue
    }
    let data : Data = match kind {
      b'0' | b'\x00' =>
        match payload {
          Some(bytes) => Stored(Regular(bytes))
          None => Skipped(size)
        }
      b'5' if size == 0L => Stored(Directory)
      b'1' if size == 0L =>
        Stored(
          HardLink(
            match attributes.link {
              Some(target) => target
              None => text(header, 157, 100)
            },
          ),
        )
      b'2' | b'3' | b'4' | b'6' if size == 0L => Stored(Special)
      _ => raise @archivefs.ArchiveError("unsupported ustar header: " + name)
    }
    guard count < @archivefs.MAX_ENTRIES else {
      raise @archivefs.ArchiveError("too many archive members")
    }
    count += 1
    let entry = {
      name,
      data,
      header,
      attributes,
      first_block,
      end_block: offset / BLOCK.to_int64(),
      header_block: if long_header {
        first_block
      } else {
        block
      },
    }
    attributes = global
    first_block = offset / BLOCK.to_int64()
    match selection {
      Some(selected) if selected.complete => ()
      Some(selected) => {
        let previous_directory = selected.directory
        let gathered = selected.gathered
        let matched = selected.select(entry.name)
        if selected.gathered != gathered {
          if stop_before_name == Some(selected.gathered) {
            return offset
          }
          emit(ReadNames(selected.gathered))
        }
        if selected.directory != previous_directory {
          emit(ChangeDirectory(selected.directory))
        }
        if matched {
          select(entry)
        } else if omitted_dirs && data is Stored(Directory) {
          emit(OmittedDirectory(name))
        }
        if selected.complete && !validate_tail {
          return offset
        }
      }
      None => select(entry)
    }
  }
  if ignore_zeros && first_block == offset / BLOCK.to_int64() && offset > 0L {
    if block_numbers && !(selection is Some(s) && s.complete) {
      emit(EndOfFile(first_block))
    }
    return offset
  }
  raise @archivefs.ArchiveError("missing end of ustar archive")
}

///|
fn put(header : FixedArray[Byte], start : Int32, value : BytesView) -> Unit {
  for i in 0..<value.length() {
    header[start + i] = value[i]
  }
}

///|
fn octal(
  header : FixedArray[Byte],
  start : Int32,
  width : Int32,
  value : Int64,
) -> Unit {
  for i = width - 1, n = value; i >= 0; i = i - 1, n = n >> 3 {
    header[start + i] = (48 + (n.to_int() & 7)).to_byte()
  }
}

///|
fn put_ustar_name(
  header : FixedArray[Byte],
  encoded : Bytes,
  name : String,
) -> Unit raise {
  if encoded.length() <= 100 {
    put(header, 0, encoded)
    return
  }
  for i in 1..<encoded.length() {
    if encoded[i] == b'/' &&
      i <= 155 &&
      i + 1 < encoded.length() &&
      encoded.length() - i - 1 <= 100 {
      put(header, 345, encoded[:i])
      put(header, 0, encoded[i + 1:])
      return
    }
  }
  raise @archivefs.ArchiveError("name exceeds ustar fields: " + name)
}

///|
pub struct Encoded {
  bytes : Bytes
  flushed_length : Int32
}

///|
pub(all) enum Format {
  Ustar
  Gnu
  OldGnu
  Pax
  V7
}

///|
pub(all) struct HeaderOptions {
  format : Format
  file_mode : Int32
  directory_mode : Int32
  owner : (Int32, Bytes)
  group : (Int32, Bytes)
  mtime : Int64
  mtime_nanos : Int32
  numeric_owner : Bool
  pax : PaxOptions
}

///|
pub let defaults : HeaderOptions = {
  format: Ustar,
  file_mode: 0o644,
  directory_mode: 0o755,
  owner: (0, b""),
  group: (0, b""),
  mtime: 0L,
  mtime_nanos: 0,
  numeric_owner: false,
  pax: {
    delete: [],
    header_name: "%d/PaxHeaders/%f",
    global_name: "GlobalHead.1",
  },
}

///|
let zeros : Bytes = Bytes::make(BLOCK, 0)

///|
fn append_record(
  output : @buffer.Buffer,
  header : FixedArray[Byte],
  format : Format,
  payload : BytesView,
) -> Unit raise {
  let padding = (BLOCK - payload.length() % BLOCK) % BLOCK
  guard @archivefs.MAX_BYTES - output.length() >=
    payload.length() + padding + 3 * BLOCK else {
    raise @archivefs.ArchiveError("archive size limit exceeded")
  }
  match format {
    Gnu | OldGnu => put(header, 257, b"ustar  \x00")
    Ustar | Pax => put(header, 257, b"ustar\x0000")
    V7 => ()
  }
  if header[156] != b'V' {
    octal(header, 124, 11, payload.length().to_int64())
  }
  octal(header, 148, 6, checksum(Bytes::from_array(header)).to_int64())
  header[155] = b' '
  output.write_bytesview(Bytes::from_array(header))
  output.write_bytesview(payload)
  output.write_bytesview(zeros[:padding])
}

///|
pub fn write(
  entries : ArrayView[@archivefs.Member],
  record_size~ : Int32 = 10240,
  options~ : HeaderOptions = defaults,
  label? : (String, Int64),
  clamp? : ArrayView[Int64],
  prefix~ : BytesView = b"",
) -> Encoded raise {
  let output = @buffer.Buffer()
  if !prefix.is_empty() {
    output.write_bytesview(prefix)
  }
  if label is Some((name, seconds)) {
    append_volume(output, options, name, seconds)
  }
  for i, entry in entries {
    let header = FixedArray::make(BLOCK, b'\x00')
    let payload : BytesView = match entry.content {
      Regular(bytes) => bytes
      Directory | HardLink(_) => b""
      Special =>
        raise @archivefs.ArchiveError(
          "unsupported archive member: " + entry.name,
        )
    }
    let mode = if entry.content is Directory {
      options.directory_mode
    } else {
      options.file_mode
    }
    let mtime = match clamp {
      Some(times) => options.mtime.min(times[i])
      None => options.mtime
    }
    guard mtime >= 0L && mtime <= 0o77777777777L else {
      raise @archivefs.ArchiveError(
        "modification time exceeds the tar octal field",
      )
    }
    let target = match entry.content {
      HardLink(name) => @utf8.encode(name)
      _ => b""
    }
    put_names(output, header, entry.name, target, options, mtime)
    octal(header, 100, 7, mode.to_int64())
    octal(header, 108, 7, options.owner.0.to_int64())
    octal(header, 116, 7, options.group.0.to_int64())
    octal(header, 136, 11, mtime)
    header[156] = match entry.content {
      Directory => b'5'
      HardLink(_) => b'1'
      _ => if options.format is V7 { b'\x00' } else { b'0' }
    }
    if !(options.format is V7) {
      put(header, 265, options.owner.1)
      put(header, 297, options.group.1)
    }
    append_record(output, header, options.format, payload)
  }
  let body_length = output.length()
  let bytes = finish(output, record_size)
  // GNU flushes a full record when it requests the next block. A fatal
  // positional option leaves the current record unwritten.
  let flushed_length = (body_length - 1).max(0) / record_size * record_size
  { bytes, flushed_length, }
}

///|
/// Append the two zero blocks and round the image up to a whole record.
pub fn finish(output : @buffer.Buffer, record_size : Int32) -> Bytes raise {
  guard record_size > 0 &&
    record_size % BLOCK == 0 &&
    record_size <= @archivefs.MAX_BYTES else {
    raise @archivefs.ArchiveError("invalid ustar record size")
  }
  let after_end = output.length() + 2 * BLOCK
  let padding = (record_size - after_end % record_size) % record_size
  guard after_end + padding <= @archivefs.MAX_BYTES else {
    raise @archivefs.ArchiveError("archive size limit exceeded")
  }
  output.write_bytesview(Bytes::make(2 * BLOCK + padding, 0))
  output.to_bytes()
}
