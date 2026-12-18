///|
async test "missing path diagnostics distinguish a regular ancestor from a missing one" {
  let root = @fs.tmpdir(prefix="parent-kind-")
  defer @fs.rmdir(root, recursive=true)
  @fs.write_file(root + "/plain", b"")
  assert_true(non_directory_parent(root + "/plain/child"))
  assert_true(non_directory_parent(root + "/plain/missing/child"))
  assert_true(non_directory_parent(root + "/plain/"))
  assert_false(non_directory_parent(root + "/absent/child"))
  assert_false(non_directory_parent(root + "/absent"))
}
