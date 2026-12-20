///|
test "find reports an unavailable file identity" {
  try require_identity(None) catch {
    err =>
      assert_eq(
        metadata_message(err, "file identity"),
        "unsupported capability: file identity metadata",
      )
  } noraise {
    _ => fail("an unavailable identity must reject the comparison")
  }
}

///|
async test "find keeps the original reference alive when its name is replaced" {
  if @async.platform is Windows {
    return
  }
  let root = @fs.tmpdir(prefix="mooncmd-find-samefile")
  defer @fs.remove(root, recursive=true)
  let path = root + "/reference"
  @fs.write_binary(path, b"same bytes")
  let pins : Array[@xfs.File] = []
  defer pins.each(file => file.close())
  let id = reference_identity(path, false, pins)
  assert_eq(pins.length(), 1)
  @fs.remove(path)
  @fs.write_binary(path, b"same bytes")
  assert_true(pins[0].identity() == Some(id))
  assert_false(@xfs.identity(path) == Some(id))
}
