///|
async test "listing skips a large PAX payload and its padding before the next header" {
  let root = @fs.tmpdir(prefix="tar-list-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/large.tar"
  let index = root + "/index"
  let image = @ustar.write(
      [
        { name: "éabcdef", content: Regular(b""), },
        { name: "tail", content: Directory, },
      ],
      options={ ..@ustar.defaults, format: Pax, },
    ).bytes
  // Replace the path override with a same-length size override. Leave a
  // hole for 64 MiB + 1 byte and the rest of its last block.
  assert_eq(image[512:529], b"17 path=\xc3\xa9abcdef\n")
  {
    let file = @fs.create(path)
    defer file.close()
    file.write(image[:512])
    file.write(b"17 size=67108865\n")
    file.write(image[529:1536])
    file.at(1536L + 67108864L + 512L).write(image[1536:])
  }
  tar(["-tvf", path, "--index-file", index])
  let listing = @fs.read_text(index)
  assert_true(listing.contains("67108865"))
  assert_true(listing.contains("tail"))
}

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
  assert_true(entries[0].content() is Regular(data) && data == b"second")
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

///|
async test "failed append preserves the archive and existing index" {
  let root = @fs.tmpdir(prefix="tar-append-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/archive.tar"
  let index = root + "/index"
  let original = @ustar.write([{ name: "one", content: Regular(b"first"), }]).bytes
  @fs.write_binary(path, original)
  @fs.write_binary(root + "/two", b"second")
  @fs.write_binary(index, b"one\n")
  let refused = try {
    tar(["-rvf", path, "--index-file", index, "-C", root, "two", "missing"])
    false
  } catch {
    TarUsage(_) => true
    error => raise error
  }
  assert_true(refused)
  assert_eq(@fs.read_binary(path), original)
  assert_eq(@fs.read_binary(index), b"one\n")
}
