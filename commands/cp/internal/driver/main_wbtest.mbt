///|
test "cp overwrite flags are absent by default" {
  let parsed = @args.parse(["source", "destination"], [
    @args.flag("force", short='f'),
    @args.flag("no-clobber", short='n'),
    @args.flag("interactive", short='i'),
  ]) catch {
    _ => fail("parse failed")
  }
  assert_eq(
    parsed.last_occurrence(["force", "no-clobber", "interactive"]),
    None,
  )
  assert_false(parsed.contains("interactive"))
}

///|
fn copy_options() -> CpOptions {
  {
    remove_destination: false,
    recursive: true,
    operation: Contents(sparse=Auto, reflink=Auto),
    copy_contents: false,
    keep_directory_symlink: false,
    mounts: None,
    report: Quiet,
    traversal: NeverFollowLinks,
    update: @fsops.UpdateAll,
    preserve_permissions: false,
  }
}

///|
async test "cp shares tree preflight and rejects later conflicts before any copy" {
  let root = @fs.tmpdir(prefix="mooncmd-cp-preflight")
  defer @fs.rmdir(root, recursive=true)
  @fs.mkdir(root + "/source")
  @fs.mkdir(root + "/target")
  @fs.write_file(root + "/source/a", "new a")
  @fs.write_file(root + "/source/z", "new z")
  @fs.write_file(root + "/target/z", "old z")
  try copy_one(root + "/source", root + "/target", copy_options()) catch {
    @fsops.FsOpError(message) =>
      assert_true(message.contains("overwriting an existing file"))
    error => raise error
  } noraise {
    _ => fail("existing destination must be rejected")
  }
  assert_true(@fsops.kind_if_exists(root + "/target/a") is None)
  assert_eq(@fs.read_file(root + "/target/z").text(), "old z")
}

///|
async test "cp creates an empty directory and reuses an existing directory" {
  let root = @fs.tmpdir(prefix="mooncmd-cp-empty")
  defer @fs.rmdir(root, recursive=true)
  @fs.mkdir(root + "/source")
  copy_one(root + "/source", root + "/target", copy_options())
  assert_true(@fs.kind(root + "/target") is Directory)
  @fs.write_file(root + "/target/keep", b"keep")
  copy_one(root + "/source", root + "/target", copy_options())
  assert_eq(@fs.read_file(root + "/target/keep").binary(), b"keep")
}
