///|
test "realpath options parse existing and zero modes" {
  let parsed = @args.parse(["-ez", "--", "one", "two"], option_specs())
  assert_true(parsed.contains("canonicalize-existing"))
  assert_true(parsed.contains("zero"))
  assert_false(parsed.contains("help"))
  assert_false(parsed.contains("version"))
  assert_eq(parsed.operands, ["one", "two"])
}

///|
async test "realpath resolves an existing file and rejects a missing path" {
  let root = @fs.tmpdir(prefix="mooncmd-realpath")
  defer @fs.remove(root, recursive=true)
  let file_path = root + "/entry"
  @fs.write_binary(file_path, b"")
  let expected = @fs.realpath(file_path)
  assert_eq(resolve(file_path, Existing, Physical), expected)
  try resolve(root + "/missing", Existing, Physical) catch {
    error =>
      assert_eq(@pathresolve.error_text(error), "No such file or directory")
  } noraise {
    _ => fail("missing paths must be rejected")
  }
}
