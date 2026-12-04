///|
async test "preview size reads metadata for files larger than the creation limit" {
  let root = @fs.tmpdir(prefix="zip-preview-")
  defer @fs.remove(root, recursive=true)
  let source = root + "/large"
  let file = @fs.open(source, mode=WriteOnly, create_mode=CreateNew)
  defer file.close()
  file.at(@archivefs.MAX_BYTES.to_int64()).write(b"x")
  let item : Entry = { source, name: "large", directory: false, }
  assert_eq(item.size(), @archivefs.MAX_BYTES.to_uint64() + 1UL)
}
