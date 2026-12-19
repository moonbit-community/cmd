///|
async test "successive creations leave both files intact" {
  let root = @fs.tmpdir(prefix="mktemp-")
  defer @fs.rmdir(root, recursive=true)
  let template = parse_template(root + "/example.XXXXXX", None)
  let first = create_unique(template, false)
  @fs.write_file(first, b"kept")
  let second = create_unique(template, false)
  assert_true(first.has_prefix(root + "/example."))
  assert_eq(first.length(), template.prefix.length() + 6)
  assert_true(first != second)
  assert_eq(@fs.read_file(first).binary(), b"kept")
  assert_eq(@fs.read_file(second).binary(), b"")
}
