///|
async test "trailing separators allow missing leaves but require directories for existing names" {
  let root = @fs.tmpdir(prefix="resolve-")
  defer @fs.remove(root, recursive=true)
  @fs.write_binary(root + "/file", b"")
  for strip in [true, false] {
    let base = @pathresolve.resolve_path(root, Existing, strip)
    assert_eq(
      @pathresolve.resolve_path(root + "/new///", AllButLast, strip),
      base + @path.sep.to_string() + "new",
    )
    for
      (name, policy, message) in [
        ("new/", @pathresolve.Existing, "No such file or directory"),
        ("new/child/.", AllButLast, "No such file or directory"),
        ("new/child/../other", AllButLast, "No such file or directory"),
        ("new/.", AllButLast, "No such file or directory"),
        ("new/../x", AllButLast, "No such file or directory"),
        ("file/", AllButLast, "Not a directory"),
        ("file/..", Existing, "Not a directory"),
      ] {
      try @pathresolve.resolve_path(root + "/" + name, policy, strip) catch {
        error => assert_eq(@pathresolve.error_text(error), message)
      } noraise {
        _ => fail("accepted " + name)
      }
    }
  }
}

///|
test "relative realpath output respects whole component boundaries" {
  let root = if @platform.is_windows() { "C:\\base" } else { "/base" }
  let child = root + @path.sep.to_string() + "child"
  assert_true(@pathresolve.inside(root, root))
  assert_true(@pathresolve.inside(child, root))
  assert_false(@pathresolve.inside(root, child))
  assert_false(@pathresolve.inside(root + "ish", root))
  assert_eq(@pathresolve.relative_path(root, root), ".")
  assert_eq(@pathresolve.relative_path(child, root), "child")
}
