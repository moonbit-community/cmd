///|
priv enum Source {
  RegularFile(@fs.File)
  Memory(Bytes)
}

///|
async fn Source::read_at(self : Source, offset : Int32, n : Int32) -> BytesView {
  guard offset >= 0 && n >= 0 else {
    raise @archivefs.ArchiveError("invalid ZIP read range")
  }
  match self {
    RegularFile(file) => file.at(offset.to_int64()).read_exactly(n)[:]
    Memory(bytes) => {
      guard offset <= bytes.length() && n <= bytes.length() - offset else {
        raise @archivefs.ArchiveError("invalid ZIP read range")
      }
      bytes[offset:offset + n]
    }
  }
}

///|
async fn Source::read_range(self : Source, range : @zip.ReadRange) -> BytesView {
  self.read_at(range.offset().to_int(), range.length())
}

///|
async fn Source::size(self : Source) -> Int64 {
  match self {
    RegularFile(file) => file.size()
    Memory(bytes) => bytes.length().to_int64()
  }
}

///|
async fn Source::directory(self : Source) -> @zip.Directory {
  @archivefs.zip_directory(self.size(), range => self.read_range(range))
}

///|
async fn Source::read_entry(
  self : Source,
  directory : @zip.Directory,
  index : Int32,
  scratch : FixedArray[Byte],
  write : async (BytesView) -> Unit,
  text~ : Bool = false,
) -> Unit {
  let reader = directory.open_entry(
    index,
    limits=@zip.EntryReadLimits(
      max_output_bytes=directory.entries()[index].uncompressed_size(),
    ),
  )
  let mut after_cr = false
  for input = b""[:] {
    let step = reader.step(input, scratch.mut_view())
    let mut n = reader.last_produced()
    // The codec has already accounted for the raw bytes in the CRC. Unix
    // text output can only shrink, so compact it in the caller's scratch.
    if text {
      let mut end = 0
      for i in 0..<n {
        let byte = scratch[i]
        if byte != b'\x1a' && !(after_cr && byte == b'\n') {
          scratch[end] = if byte == b'\r' { b'\n' } else { byte }
          end += 1
        }
        after_cr = byte == b'\r'
      }
      n = end
    }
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

///|
async fn Source::details(
  self : Source,
  directory : @zip.Directory,
) -> Array[@listing.Detail] {
  @listing.directory_details(self.size().to_int(), directory, (offset, n) => {
    self.read_at(offset, n)
  })
}
