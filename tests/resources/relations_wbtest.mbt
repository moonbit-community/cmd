///|
async test "single record controls require an empty first fragment and the complete source" {
  let root = @fs.tmpdir(prefix="cmd-resource-relations-")
  defer @fs.remove(root, recursive=true)
  let source = root + "/source"
  let payload = "x".repeat(65536) + "tail\n"
  @fs.write_text(source, payload)
  let effects = root + "/effects"
  @fs.mkdir(effects)
  @fs.write_binary(effects + "/part-00", b"")
  @fs.write_text(effects + "/part-01", payload)
  assert_true(single_record_fragments_match(source, effects))
  @fs.write_text(effects + "/part-01", "x".repeat(65536) + "fail\n")
  assert_false(single_record_fragments_match(source, effects))
  @fs.write_text(effects + "/part-01", payload)
  @fs.write_binary(effects + "/part-02", b"")
  assert_false(single_record_fragments_match(source, effects))
  @fs.remove(effects + "/part-02")
  @fs.write_binary(effects + "/part-00", b"unexpected")
  assert_false(single_record_fragments_match(source, effects))
}

///|
async test "resource input preserves exact requested size and complete fragment coverage" {
  let root = @fs.tmpdir(prefix="cmd-resource-input-")
  defer @fs.remove(root, recursive=true)
  let input = root + "/input"
  write_input(input, 65539L, 80L, false, true)
  let bytes = @fs.read_binary(input)
  assert_eq(bytes.length(), 65539)
  assert_eq(bytes[bytes.length() - 1], b'\n')
  assert_true(bytes.iter().any(byte => byte == b'\x00'))
  assert_true(bytes.iter().any(byte => byte == b'\xff'))
  let repeat = root + "/repeat"
  write_input(repeat, 65539L, 80L, false, true)
  assert_true(@harness.files_equal(input, repeat))
  let effects = root + "/effects"
  @fs.mkdir(effects)
  let features : ContentInput = {
    bytes: 65539L,
    rows: 3L,
    short_record_bytes: 0L,
    mixed: false,
    section_offsets: [2L, 65536L],
  }
  @fs.write_binary(effects + "/part-000000", bytes[:2].to_owned())
  @fs.write_binary(effects + "/part-000001", bytes[2:65536].to_owned())
  @fs.write_binary(effects + "/part-000002", bytes[65536:].to_owned())
  assert_true(content_fragments_match(input, effects, features))
  @fs.write_binary(effects + "/part-000002", b"")
  assert_false(content_fragments_match(input, effects, features))
}

///|
test "long records override mixed byte markers but keep ordinary diff and section workloads" {
  assert_true(
    input_layout("wc", "legacy-command-profile", true, true) is LongRecord,
  )
  assert_true(
    input_layout("wc", "legacy-command-profile", false, true) is MixedBytes,
  )
  assert_true(
    input_layout("rev", "legacy-command-profile", false, true) is MixedText,
  )
  assert_true(
    input_layout("diff", "distributed-interior-edits", true, true)
    is DiffRecords,
  )
  assert_true(
    input_layout("csplit", "repeated-interior-sections", true, true) is Sections,
  )
  assert_true(
    input_layout("csplit", "single-record-control", true, true) is LongRecord,
  )
}
