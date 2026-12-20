///|
async test "candidate regeneration preserves published manifests and frozen expectations" {
  let root = @fs.tmpdir(prefix="release-manifest-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/output.json"
  let candidate : Json = { "candidate": true, "case_ids": ["current"] }
  write_candidate(path, { "candidate": true, "case_ids": ["previous"] })
  write_candidate(path, candidate)
  assert_eq(@json.parse(@fs.read_text(path)), candidate)
  let snapshots : Array[Json] = [
    { "candidate": false, "case_ids": ["published"] },
    { "schema": 2, "cases": [] },
  ]
  for frozen in snapshots {
    let contents = frozen.stringify()
    @fs.write_text(path, contents)
    try write_candidate(path, candidate) catch {
      _ => assert_eq(@fs.read_text(path), contents)
    } noraise {
      _ => fail("replaced published input with a candidate")
    }
  }
}
