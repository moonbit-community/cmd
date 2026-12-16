///|
async test "update skips an unchanged file and delete preserves other payloads" {
  let root = @fs.tmpdir(prefix="tar-edit-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/archive.tar"
  @fs.write_binary(root + "/one", b"first")
  @fs.write_binary(root + "/two", b"second")
  tar(["-cWf", path, "-C", root, "one"])
  tar(["-rf", path, "-C", root, "two"])
  tar(["-uf", path, "-C", root, "two"])
  let original = @fs.read_binary(path)
  assert_eq(@ustar.read(original).map(e => e.name), ["one", "two"])
  tar(["--delete", "--backup", "-f", path, "one"])
  assert_eq(@fs.read_binary(path + "~"), original)
  let entries = @ustar.read(@fs.read_binary(path))
  assert_eq(entries.map(e => e.name), ["two"])
  assert_true(entries[0].content is Regular(data) && data == b"second")
}

///|
async test "editing rejects a nonzero trailer without replacing the archive" {
  let root = @fs.tmpdir(prefix="tar-trailer-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/bad.tar"
  let bytes = @ustar.write([{ name: "one", content: Regular(b"a"), }]).bytes +
    b"tail"
  @fs.write_binary(path, bytes)
  let refused = try {
    tar(["-f", path, "--delete", "one"])
    false
  } catch {
    TarUsage(_) => true
    error => raise error
  }
  assert_true(refused)
  assert_eq(@fs.read_binary(path), bytes)
}
