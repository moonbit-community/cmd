///|
async test "complete shared jq adapter corpus preserves independent expectations" {
  let value = @json.parse(@fs.read_file("engine/fixtures/adapter.json").text())
  guard value
    is {
      "schema": Number(1, ..),
      "count": Number(count, ..),
      "cases": Array(cases),
      ..
    } &&
    count == 28 &&
    cases.length() == 28 else {
    fail("invalid or incomplete jq adapter corpus")
  }
  let seen : Set[String] = Set([])
  for record in cases {
    guard record
      is {
        "id": String(id),
        "query": String(query),
        "input": input,
        "expected": Array(expected),
        ..
      } &&
      !id.is_empty() &&
      !seen.contains(id) else {
      fail("invalid or duplicate jq adapter record")
    }
    seen.insert(id)
    assert_eq(@engine.compile(query).apply(input), expected, msg=id)
  }
}

///|
test "sorting and grouping reject outer types before evaluating keys and propagate key errors" {
  for name in ["sort_by", "group_by"] {
    let filter = @engine.compile(name + "(.)")
    for input in ["null", "42", "{}", "\"text\""] {
      try filter.apply(@json.parse(input)) catch {
        _ => ()
      } noraise {
        _ => fail(name + " accepted " + input)
      }
    }
    let query = "try " + name + "(. / 0) catch \"caught\""
    assert_eq(@engine.compile(query).apply([1, 2]), [Json::string("caught")])
  }
}
