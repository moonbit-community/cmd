///|
async test "stored and deflated members round trip with and without extended times" {
  let root = @fs.tmpdir(prefix="zip-encoding-")
  defer @fs.remove(root, recursive=true)
  let small = b"abc"
  let repeated = @utf8.encode("repeat".repeat(400))
  @fs.write_binary(root + "/s", small)
  @fs.write_binary(root + "/r", repeated)
  let inputs : Array[@inputs.Entry] = [
    { name: "s", source: root + "/s", directory: false, },
    { name: "r", source: root + "/r", directory: false, },
    { name: "empty/", source: root, directory: true, },
  ]
  let (packed, stats) = create(inputs, level=9, suffixes=[], extra_times=true)
  let (stripped, _) = create(inputs, level=9, suffixes=[], extra_times=false)
  assert_eq(packed.length() - stripped.length(), 3 * 2 * 9)
  assert_true(stats[0].compression is Fallback)
  assert_true(stats[1].compression is Deflated)
  assert_true(stats[1].packed < stats[1].size)
  for archive in [packed, stripped] {
    let contents = @zip.read_all(archive)
    assert_eq(contents.get("s").unwrap(), small[:])
    assert_eq(contents.get("r").unwrap(), repeated[:])
    let directory = @archivefs.zip_directory(archive.length().to_int64(), range => {
      let start = range.offset().to_int()
      archive[start:start + range.length()]
    })
    let entries = directory.entries()
    assert_eq(entries.map(record => record.method_id()), [0, 8, 0])
    assert_true(entries[0].dos_date() != 0)
    assert_true(entries[2].is_directory())
  }
}

///|
async test "descriptors, text flags and comments agree with the decoded archive" {
  let root = @fs.tmpdir(prefix="zip-comments-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/notes"
  @fs.write_binary(path, b"abc\n")
  let inputs : Array[@inputs.Entry] = [
    { name: "notes", source: path, directory: false, },
  ]
  for level in [0, 6] {
    let (bytes, _) = create(
      inputs,
      level~,
      suffixes=[],
      extra_times=false,
      descriptors=true,
      endings=ToCRLF,
      comments=_ => ([b"member note"], b"hello\r\nworld"),
    )
    let decoded = @zip.read_all(bytes)
    assert_eq(decoded.get("notes").unwrap(), b"abc\r\n"[:])
    assert_eq(decoded.comment(), b"hello\r\nworld"[:])
    assert_true((bytes[6] & b'\x08') != b'\x00')
    let central = bytes.rev_find(b"PK\x01\x02").unwrap()
    assert_eq(bytes[central - 16:central - 12], b"PK\x07\x08"[:])
    assert_eq(bytes[central + 36], if level == 0 { b'\x00' } else { b'\x01' })
    assert_eq(bytes[central + 32], b'\x0b')
    assert_eq(bytes[central + 51:central + 62], b"member note"[:])
  }
}

///|
test "CRLF expansion respects the remaining payload budget" {
  let mode : LineEndings = ToCRLF
  assert_eq(mode.translate(b"\na\n", 5), b"\r\na\r\n")
  let rejected = try {
    ignore(mode.translate(b"\na\n", 4))
    false
  } catch {
    @archivefs.ArchiveError(_) => true
  }
  assert_true(rejected)
}
