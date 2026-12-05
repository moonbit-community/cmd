///|
async test "missing path diagnostics distinguish a regular ancestor from a missing one" {
  let root = @binary_fs.tmpdir(prefix="parent-kind-")
  defer @binary_fs.remove(root, recursive=true)
  @binary_fs.write_binary(root + "/plain", b"")
  assert_true(non_directory_parent(root + "/plain/child"))
  assert_true(non_directory_parent(root + "/plain/missing/child"))
  assert_true(non_directory_parent(root + "/plain/"))
  assert_false(non_directory_parent(root + "/absent/child"))
  assert_false(non_directory_parent(root + "/absent"))
}
