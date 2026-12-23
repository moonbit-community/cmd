///|
async test "ustar keeps prefix names, binary payloads and empty directories" {
  let name = "folder/".repeat(25) + "data"
  let archive = @ustar.write([
      { name: "empty/", content: Directory, },
      { name, content: Regular(b"a\x00b\xff"), },
    ]).bytes
  let entries = @ustar.read(archive)
  assert_eq(entries.length(), 2)
  assert_true(entries[0].content() is Directory)
  assert_eq(entries[1].name, name)
  guard entries[1].content() is Regular(bytes) else {
    fail("expected regular entry")
  }
  assert_eq(bytes, b"a\x00b\xff")
}

///|
async test "ustar rejects corrupt checksum and incomplete final records" {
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
async test "listing validates skipped contents, padding and later headers" {
  let archive = @ustar.write([{ name: "file", content: Regular(b"abc"), }]).bytes
  for
    (length, message) in [
      (514, "truncated ustar entry: file"),
      (515, "truncated ustar padding"),
      (1025, "missing end of ustar archive"),
      (1536, "invalid end of ustar archive"),
    ] {
    let reader = @io.MemoryReader(writer => writer.write(archive[:length]))
    defer reader.close()
    try @ustar.scan(Listing(reader), _ => ()) catch {
      @archivefs.ArchiveError(reason) => assert_eq(reason, message)
      err => raise err
    } noraise {
      _ => fail("truncated stream accepted")
    }
  }
}

///|
async test "a ustar hard-link header names its first member and has no data blocks" {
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

///|
async test "extended names span blocks and override incomplete UTF-8 in fallback fields" {
  let name = "x".repeat(99) + "界".repeat(350) + "\n="
  for format in [@ustar.Gnu, OldGnu, Pax] {
    let archive = @ustar.write(
        [
          { name, content: Regular(b"ab"), },
          { name: "alias", content: HardLink(name), },
          { name: "tail", content: Directory, },
        ],
        options={ ..@ustar.defaults, format, },
      ).bytes
    let rows = @ustar.read(archive)
    assert_eq(rows.map(row => row.name), [name, "alias", "tail"])
    let reader = @io.MemoryReader(writer => writer.write(archive))
    defer reader.close()
    let names = []
    ignore(
      @ustar.scan(Listing(reader), record => {
        if record is Selected(entry, _) {
          names.push(entry.name)
        }
      }),
    )
    assert_eq(names, [name, "alias", "tail"])
    guard rows[1].content() is HardLink(target) else { fail("expected a link") }
    assert_eq(target, name)
    assert_true(rows[2].content() is Directory)
  }
}

///|
async test "PAX size determines the payload view and expires after one member" {
  let archive = @ustar.write(
      [
        { name: "é", content: Regular(b"abcd"), },
        { name: "b", content: Regular(b"tail"), },
      ],
      options={ ..@ustar.defaults, format: Pax, },
    ).bytes
  // Replace the eleven-byte path record without changing the header or padding.
  let input = archive[:512].to_owned() +
    b"11 size=03\n" +
    archive[523:].to_owned()
  let rows = @ustar.read(input)
  guard rows[0].content() is Regular(first) &&
    rows[1].content() is Regular(second) else {
    fail("expected regular files")
  }
  assert_eq(first, b"abc")
  assert_eq(second, b"tail")
}

///|
async test "malformed or dangling extensions cannot expose the fallback member" {
  let archive = @ustar.write([{ name: "é", content: Regular(b"a"), }], options={
      ..@ustar.defaults,
      format: Pax,
    }).bytes
  for
    bad in [
      b"00 path=ok\n", b"12 path=ok\n", b"11 path=ok!", b"11 path=\x00x\n", b"11 size=-1\n",
    ] {
    let input = archive[:512].to_owned() + bad + archive[523:].to_owned()
    try @ustar.read(input) catch {
      _ => ()
    } noraise {
      _ => fail("accepted malformed PAX record")
    }
  }
  try @ustar.read(archive[:1024].to_owned() + Bytes::make(1024, 0)) catch {
    _ => ()
  } noraise {
    _ => fail("accepted dangling PAX header")
  }
}

///|
async test "volume headers stay separate from extractable files" {
  for format in [@ustar.Gnu, OldGnu, Pax] {
    let archive = @ustar.write(
        [{ name: "a", content: Regular(b"data"), }],
        options={ ..@ustar.defaults, format, },
        label=("archive", 123L),
      ).bytes
    let names = []
    let _ = @ustar.scan(Image(archive), record => {
      if record is Volume(label) {
        names.push(label.name)
      }
    })
    assert_eq(names, ["archive"])
    assert_eq(@ustar.read(archive).map(row => row.name), ["a"])
  }
}

///|
test "global substitutions advance past empty matches and visit the end once" {
  let rules = @ustar.Transforms::new()
  rules.add("s/x*/z/g")
  let rows = rules.stored([
    { name: "ab", content: Regular(b"x"), },
    { name: "xxax", content: Regular(b"x"), },
  ])
  assert_eq(rows.map(row => row.name), ["zazbz", "zaz"])
}

///|
async test "PAX headers store transformed long paths and hard link targets together" {
  let prefix = "界".repeat(120) + "/"
  let rules = @ustar.Transforms::new()
  rules.add("s|^|\{prefix}|")
  let members = rules.stored([
    { name: "a", content: Regular(b"file"), },
    { name: "b", content: HardLink("a"), },
  ])
  let archive = @ustar.write(members, options={
      ..@ustar.defaults,
      format: Pax,
    }).bytes
  let rows = @ustar.read(archive)
  assert_eq(rows.map(row => row.name), [prefix + "a", prefix + "b"])
  guard rows[1].content() is HardLink(link) else { fail("expected a link") }
  assert_eq(link, rows[0].name)
}
