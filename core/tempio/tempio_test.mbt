///|
async test "a temporary prefix cannot select another directory" {
  for prefix in ["sub/name", "sub\\name"] {
    try @tempio.Directory::new(prefix~) catch {
      @tempio.TemporaryError(_) => ()
      error => raise error
    } noraise {
      child => {
        child.close()
        fail("accepted a path prefix")
      }
    }
  }
}

///|
async test "temporary directories are exclusive, scoped and idempotently cleaned" {
  let parent = @tempio.Directory::new(prefix="cmd-tempio-test-")
  defer parent.close()
  let a = @tempio.Directory::new(prefix="child-", parent=Some(parent.path()))
  let b = @tempio.Directory::new(prefix="child-", parent=Some(parent.path()))
  assert_true(a.path() != b.path())
  @fs.write_binary(a.path() + "/record", b"data")
  a.close()
  a.close()
  b.close()
  assert_eq(@fs.readdir(parent.path()).length(), 0)
}

///|
async fn expect_replacement(child : @tempio.Directory) -> Unit {
  try child.close() catch {
    @tempio.TemporaryError(_) => ()
    error => raise error
  } noraise {
    _ => fail("accepted a replacement at the temporary path")
  }
}

///|
async test "cleanup preserves replacements and can retry when the original returns" {
  let parent = @tempio.Directory::new(prefix="cmd-tempio-test-")
  defer parent.close()
  let child = @tempio.Directory::new(
    prefix="child-",
    parent=Some(parent.path()),
  )
  let path = child.path()
  let original = parent.path() + "/original"
  @fs.rename(path, original)
  @fs.write_binary(path, b"replacement")
  expect_replacement(child)
  assert_eq(@fs.read_binary(path), b"replacement")
  @fs.remove(path)
  @fs.mkdir(path)
  @fs.write_binary(path + "/record", b"other")
  expect_replacement(child)
  assert_eq(@fs.read_binary(path + "/record"), b"other")
  @fs.remove(path, recursive=true)
  if !(@async.platform is Windows) {
    @fs.symlink(target=original, path)
    expect_replacement(child)
    @fs.remove(path)
  }
  @fs.rename(original, path)
  child.close()
  assert_eq(@fs.readdir(parent.path()).length(), 0)
  @fs.mkdir(path)
  child.close()
  assert_eq(@fs.readdir(parent.path()).length(), 1)
}
