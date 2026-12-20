///|
async test "range copy preserves exact offsets and rejects incomplete extents" {
  let root = @tempio.Directory::new(prefix="cmd-range-test-")
  defer root.close()
  @fs.write_binary(root.path() + "/data", b"prefix-data-tail")
  let file = @fs.open(root.path() + "/data", mode=ReadOnly)
  defer file.close()
  let bytes = @buffer.Buffer()
  let output = @stream.sink("range", data => bytes.write_bytesview(data))
  copy_range(file, 7L, 11L, FixedArray::make(3, b'\x00'), output)
  assert_eq(bytes.to_bytes(), b"data")
  let failed = try {
    copy_range(file, 0L, 100L, FixedArray::make(8, b'\x00'), output)
    false
  } catch {
    @io.ReaderError::UnexpectedEof => true
    _ => false
  }
  assert_true(failed)
}
