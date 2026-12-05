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
  assert_false(stats[0].deflated)
  assert_true(stats[1].deflated)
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
