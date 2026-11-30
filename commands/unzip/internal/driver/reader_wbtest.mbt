///|
async test "selected DEFLATE entries drain every output slice through the directory reader" {
  let data = Bytes::makei(196613, i => (i % 251).to_byte())
  let archive = @zip.Archive()
  archive.insert("multi-block", data, compression=Deflate)
  let source = Source::Memory(@zip.write(archive))
  let directory = source.directory()
  let decoded = @buffer.Buffer()
  let scratch = FixedArray::make(97, b'\x00')
  source.read_entry(directory, 0, scratch, bytes => {
    decoded.write_bytesview(bytes)
  })
  assert_eq(decoded.to_bytes(), data)
}
