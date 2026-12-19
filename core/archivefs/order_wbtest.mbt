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

///|
async test "collection distinguishes equal member names in different source directories" {
  let root = @fs.tmpdir(prefix="archivefs-source-")
  defer @fs.remove(root, recursive=true)
  for leaf in ["a", "b"] {
    @fs.mkdir(root + "/" + leaf)
    @fs.write_binary(
      root + "/" + leaf + "/common",
      if leaf == "a" {
        b"first"
      } else {
        b"second"
      },
    )
  }
  let times = []
  let checked = []
  let entries = collect(
    ["common", "common", "./common"],
    recursive=true,
    preserve_names=true,
    check_source=source => checked.push(source),
    on_mtime=t => times.push(t),
    directory_for_operand=i => root + (if i == 1 { "/b" } else { "/a" }),
  )
  assert_eq(entries.map(entry => entry.name), ["common", "common", "./common"])
  assert_eq(checked, [
    root + "/a/common",
    root + "/b/common",
    root + "/a/common",
  ])
  let first_time = @fs.mtime(root + "/a/common").sec()
  let second_time = @fs.mtime(root + "/b/common").sec()
  assert_eq(times, [first_time, second_time, first_time])
  guard entries[0].content is Regular(first) &&
    entries[1].content is Regular(second) &&
    entries[2].content is HardLink(link) else {
    fail("unexpected archive entry types")
  }
  assert_eq(first, b"first")
  assert_eq(second, b"second")
  assert_eq(link, "common")
}

///|
async test "nested tag selection refuses a directory symlink" {
  guard !@platform.is_windows() else { return }
  let root = @fs.tmpdir(prefix="archivefs-tag-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/box")
  @fs.mkdir(root + "/other")
  @fs.write_binary(root + "/other/tag", b"tag")
  @fs.symlink(target="../other", root + "/box/nested")
  try
    collect(
      ["box"],
      recursive=true,
      preserve_names=true,
      directory_for_operand=_ => root,
      inspect_directory=(_, _, _, _) => OnlyChild("nested/tag"),
    )
  catch {
    ArchiveError(_) => ()
    error => raise error
  } noraise {
    _ => fail("collected a tag through a symlink")
  }
}
