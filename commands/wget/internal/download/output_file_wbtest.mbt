///|
async test "numbered destinations atomically create the first missing sibling" {
  let root = @fs.tmpdir(prefix="mooncmd-fsops-numbered")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let path = @fsops.join(root, "result")
  let (first_path, first) = open_unique_numbered_output(path)
  assert_eq(first_path, path)
  first.write(b"zero")
  first.close()
  @fs.write_binary(path + ".1", b"one")
  let (third_path, third) = open_unique_numbered_output(path)
  assert_eq(third_path, path + ".2")
  third.close()
}
