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

///|
async test "text conversion handles split CRLF and removes control Z after checksum verification" {
  let archive = @zip.Archive()
  archive.insert("lines", b"a\r\nb\rc\x1a\r\r\n", compression=Deflate)
  let source = Source::Memory(@zip.write(archive))
  let directory = source.directory()
  for width in [1, 2, 3, 8] {
    let decoded = @buffer.Buffer()
    source.read_entry(
      directory,
      0,
      FixedArray::make(width, b'\x00'),
      bytes => decoded.write_bytesview(bytes),
      text=true,
    )
    assert_eq(decoded.to_bytes(), b"a\nb\nc\n\n")
  }
}
