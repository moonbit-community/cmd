///|
async test "benchmark file comparison checks later chunks length and empty output" {
  let root = @fs.tmpdir(prefix="mooncmd-benchmark-files")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let left = root + "/left"
  let right = root + "/right"
  let contents = @buffer.Buffer()
  for _ in 0..<65536 {
    contents.write_byte(b'a')
  }
  contents.write_bytesview(b"tail\x00\n")
  let original = contents.to_bytes()
  @fs.write_binary(left, original)
  @fs.write_binary(right, original)
  assert_true(@harness.files_equal(left, right))
  contents.write_byte(b'x')
  @fs.write_binary(right, contents.to_bytes())
  assert_false(@harness.files_equal(left, right))
  @fs.write_binary(right, b"")
  assert_false(@harness.files_equal(left, right))
  @fs.write_binary(left, b"")
  assert_true(@harness.files_equal(left, right))
  let changed = @buffer.Buffer()
  for _ in 0..<65536 {
    changed.write_byte(b'a')
  }
  changed.write_bytesview(b"fail\x00\n")
  @fs.write_binary(left, original)
  @fs.write_binary(right, changed.to_bytes())
  assert_false(@harness.files_equal(left, right))
}
