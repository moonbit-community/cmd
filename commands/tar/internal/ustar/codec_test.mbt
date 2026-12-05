///|
test "ustar keeps prefix names, binary payloads and empty directories" {
  let name = "folder/".repeat(25) + "data"
  let archive = @ustar.write([
      { name: "empty/", content: Directory, },
      { name, content: Regular(b"a\x00b\xff"), },
    ]).bytes
  let entries = @ustar.read(archive)
  assert_eq(entries.length(), 2)
  assert_true(entries[0].content is Directory)
  assert_eq(entries[1].name, name)
  guard entries[1].content is Regular(bytes) else {
    fail("expected regular entry")
  }
  assert_eq(bytes, b"a\x00b\xff")
}

///|
test "ustar rejects corrupt checksum and incomplete final records" {
  let archive = @ustar.write([{ name: "file", content: Regular(b"x"), }]).bytes
  for malformed in [archive[1:], archive[:1024], archive[:1536]] {
    try @ustar.read(malformed) catch {
      _ => ()
    } noraise {
      _ => fail("invalid tar accepted")
    }
  }
}

///|
test "a ustar hard-link header names its first member and has no data blocks" {
  let archive = @ustar.write([
      { name: "a", content: Regular(b"payload"), },
      { name: "./a", content: HardLink("a"), },
      { name: "b", content: Regular(b"next"), },
    ]).bytes
  let rows = @ustar.read(archive)
  assert_eq(rows.map(row => (row.name, row.header_block)), [
    ("a", 0),
    ("./a", 2),
    ("b", 3),
  ])
  assert_eq(archive[1024 + 156], b'1')
  assert_eq(archive[1024 + 157:1024 + 159], b"a\x00")
  assert_eq(archive[1024 + 124:1024 + 136], b"00000000000\x00")
}
