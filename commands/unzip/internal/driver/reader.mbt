///|
priv enum Source {
  RegularFile(@fs.File)
  Memory(Bytes)
}

///|
async fn Source::read_range(self : Source, range : @zip.ReadRange) -> BytesView {
  let offset = range.offset().reinterpret_as_int64()
  let n = range.length()
  match self {
    RegularFile(file) => file.at(offset).read_exactly(n)[:]
    Memory(bytes) => bytes[offset.to_int():offset.to_int() + n]
  }
}

///|
async fn Source::directory(self : Source) -> @zip.Directory {
  let size = match self {
    RegularFile(file) => file.size()
    Memory(bytes) => bytes.length().to_int64()
  }
  guard size <= @archivefs.MAX_BYTES.to_int64() else {
    raise @archivefs.ArchiveError("archive size limit exceeded")
  }
  let reader = @zip.DirectoryReader(
    size.reinterpret_as_uint64(),
    limits=@zip.DirectoryLimits(
      max_directory_bytes=@archivefs.MAX_BYTES.to_uint64(),
      max_entries=@archivefs.MAX_ENTRIES.to_uint64(),
    ),
  )
  for input = b""[:] {
    match reader.advance(input) {
      Done(directory) => break directory
      NeedRead(range) => continue self.read_range(range)
    }
  }
}

///|
async fn Source::read_entry(
  self : Source,
  directory : @zip.Directory,
  index : Int32,
  scratch : FixedArray[Byte],
  write : async (BytesView) -> Unit,
) -> Unit {
  let reader = directory.open_entry(
    index,
    limits=@zip.EntryReadLimits(
      max_output_bytes=directory.entries()[index].uncompressed_size(),
    ),
  )
  for input = b""[:] {
    let step = reader.step(input, scratch.mut_view())
    let n = reader.last_produced()
    if n > 0 {
      write(scratch.unsafe_reinterpret_as_bytes()[:n])
    }
    match step {
      Done => break
      NeedRead(range) => continue self.read_range(range)
      NeedMoreOutput => continue b""
    }
  }
}

///|
fn special_entry(entry : @zip.DirectoryEntry) -> Bool {
  let unix = entry.creator_system() == 3 || entry.creator_system() == 19
  let kind = (entry.external_attributes() >> 28) & 15
  (entry.external_attributes() & 0x408) != 0 ||
  (unix && kind != 0 && kind != 4 && kind != 8) ||
  (entry.is_directory() && entry.uncompressed_size() != 0UL)
}
