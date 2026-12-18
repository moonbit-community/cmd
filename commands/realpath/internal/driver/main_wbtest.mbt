///|
test "realpath options parse existing and zero modes" {
  let parsed = @args.parse(["-ez", "--", "one", "two"], [
    @args.flag("canonicalize-existing", short='e'),
    @args.flag("zero", short='z'),
    @args.flag("help"),
    @args.flag("version"),
  ])
  assert_true(parsed.contains("canonicalize-existing"))
  assert_true(parsed.contains("zero"))
  assert_false(parsed.contains("help"))
  assert_false(parsed.contains("version"))
  assert_eq(parsed.operands, ["one", "two"])
}

///|
async test "realpath resolves an existing file and rejects a missing path" {
  let root = @fs.tmpdir(prefix="mooncmd-realpath")
  defer (@fs.rmdir(root, recursive=true) catch { _ => () })
  let file_path = root + "/entry"
  let file = @fs.open(file_path, mode=WriteOnly, create_mode=CreateNew)
  file.close()
  let expected = @fs.realpath(file_path)
  assert_eq(@pathresolve.resolve_path(file_path, Existing, false), expected)
  try @pathresolve.resolve_path(root + "/missing", Existing, false) catch {
    error =>
      assert_eq(@pathresolve.error_text(error), "No such file or directory")
  } noraise {
    _ => fail("missing paths must be rejected")
  }
}
