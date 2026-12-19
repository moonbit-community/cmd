///|
pub async fn zip_directory(
  size : Int64,
  read : async (@zip.ReadRange) -> BytesView,
) -> @zip.Directory {
  guard size >= 0L && size <= MAX_BYTES.to_int64() else {
    raise ArchiveError("archive size limit exceeded")
  }
  let reader = @zip.DirectoryReader(
    size.reinterpret_as_uint64(),
    limits=@zip.DirectoryLimits(
      max_directory_bytes=MAX_BYTES.to_uint64(),
      max_entries=MAX_ENTRIES.to_uint64(),
    ),
  )
  for input = b""[:] {
    match reader.advance(input) {
      Done(directory) => break directory
      NeedRead(range) => continue read(range)
    }
  }
}
