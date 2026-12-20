///|
async test "unlink refuses an empty directory without removing it" {
  let dir = @fs.tmpdir(prefix="cmd-unlink-")
  defer @fs.remove(dir)
  try unlink_one(dir) catch {
    Failure(message) => assert_eq(message, "is a directory")
    err => raise err
  } noraise {
    _ => fail("expected directory rejection")
  }
  assert_true(@fs.kind(dir) is Directory)
}
