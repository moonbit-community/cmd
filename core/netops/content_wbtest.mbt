///|
async test "response decoding handles split gzip members and output larger than one buffer" {
  let data = Bytes::make(140000, b'x')
  let first = @gzip.compress(data)
  let last = @gzip.compress(b"end")
  let output = Buffer()
  let reader = ResponseBodyReader::new(Some("GZIP"))
  for i in 0..<(first.length() - 1) {
    reader.write(first[i:i + 1].to_owned(), bytes => {
      output.write_bytesview(bytes)
    })
  }
  reader.write(first[first.length() - 1:].to_owned() + last, bytes => {
    output.write_bytesview(bytes)
  })
  reader.finish()
  assert_eq(output.to_bytes(), data + b"end")
}

///|
async test "deflate flushes pending output and incomplete streams fail on finish" {
  let plain = Bytes::make(140000, b'x')
  let content = @zlib.compress(plain)
  let reader = ResponseBodyReader::new(Some("deflate"))
  let output = Buffer()
  reader.write(content, bytes => output.write_bytesview(bytes))
  reader.finish()
  assert_eq(output.to_bytes(), plain)
  let partial = ResponseBodyReader::new(Some("deflate"))
  partial.write(content[:content.length() - 1].to_owned(), _ => ())
  try partial.finish() catch {
    TransferError(kind~, ..) => assert_eq(kind, ReceiveFailure)
  } noraise {
    _ => fail("accepted truncated deflate stream")
  }
}
