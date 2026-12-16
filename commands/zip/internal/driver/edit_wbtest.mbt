///|
async test "copy and delete preserve selected payloads and the archive comment" {
  let root = @fs.tmpdir(prefix="zip-edit-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/in.zip"
  let output = root + "/out.zip"
  let old = @zip.Archive()
  old.insert("a", b"first")
  old.insert("sub/b", b"second")
  old.set_comment(b"two files")
  let bytes = @zip.write(old)
  @fs.write_binary(path, bytes)
  zip(["-qU", path, "sub/*", "-O", output])
  assert_eq(@fs.read_binary(path), bytes)
  let copy = @zip.read_all(@fs.read_binary(output))
  assert_eq(copy.entries().map(e => e.name()), ["sub/b"])
  assert_eq(copy.get("sub/b").unwrap(), b"second"[:])
  zip(["-qd", path, "sub/*"])
  let kept = @zip.read_all(@fs.read_binary(path))
  assert_eq(kept.entries().map(e => e.name()), ["a"])
  assert_eq(kept.comment(), b"two files"[:])
  assert_eq(kept.get("a").unwrap(), b"first"[:])
}
