///|
async test "walk can follow the directory enumeration order" {
  let root = @fs.tmpdir(prefix="archivefs-order-")
  defer @fs.remove(root, recursive=true)
  // Walk requires a portable relative path. A separate working directory
  // would change all tests in this process, so use a unique relative fixture.
  let leaf = root
    .split("/")
    .last()
    .unwrap()
    .split("\\")
    .last()
    .unwrap()
    .to_owned()
  @fs.mkdir(leaf)
  defer @fs.remove(leaf, recursive=true)
  for name in ["z", "c", "k", "a", "p", "b"] {
    @fs.write_binary(leaf + "/" + name, b"")
  }
  let expected = @fs.readdir(leaf, include_hidden=true)
  let found = []
  walk([leaf], recursive=true, sort_children=false, (name, kind) => {
    if kind is Regular {
      found.push(name)
    }
  })
  assert_eq(found, expected.map(name => leaf + "/" + name))
  let members = collect([leaf], recursive=true, order_children=_ => ())
  assert_eq(members.map(entry => entry.name), [leaf + "/", ..found])
}
