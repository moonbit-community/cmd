///|
async test "comparing across blocks keeps the source cursor at byte zero" {
  let dir = @tempio.Directory::new(prefix="install-compare-")
  defer dir.close()
  let src = dir.path() + "/source"
  let dst = dir.path() + "/dest"
  let data = Bytes::make(BUFFER_SIZE * 2, b'\xff')
  @fs.write_binary(src, data)
  @fs.write_binary(dst, data)
  let input = @xfs.open(src, mode=ReadOnly)
  defer input.close()
  assert_true(same_contents(input, dst))
  {
    let file = @xfs.open(dst, mode=WriteOnly)
    defer file.close()
    file.write_at(b"\x00", position=data.length().to_int64() - 1)
  }
  assert_false(same_contents(input, dst))
  assert_eq(input.read_exactly(data.length()), data)
}

///|
async test "a simple backup cannot replace an alternate spelling of the source" {
  let dir = @tempio.Directory::new(prefix="install-backup-")
  defer dir.close()
  let dest = dir.path() + "/out"
  let source = dir.path() + "/OUT~"
  @fs.write_binary(dest, b"old")
  @fs.write_binary(source, b"source")
  if !@fs.exists(dest + "~") {
    return
  }
  try
    file(source, dest, {
      permission: 0o644,
      compare: false,
      output: Quiet,
      backup: SimpleBackup,
      suffix: "~",
    })
  catch {
    Failure(message) => assert_true(message.contains("might destroy source"))
    error => raise error
  } noraise {
    _ => fail("overwrote the source through its backup alias")
  }
  assert_eq(@fs.read_binary(source), b"source")
  assert_eq(@fs.read_binary(dest), b"old")
}
