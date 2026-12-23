///|
test "ordering compares decimal values in nested keys and preserves equal spellings" {
  let query = @engine.compile(
    "[(sort_by(.k) | map(.id)), (unique_by(.k) | map(.id)), (group_by(.k) | map(length))]",
  )
  let text =
    #|[{"k":[9007199254740993],"id":"x"},{"k":[9007199254740992],"id":"y"},{"k":[9007199254740993.00],"id":"z"}]
  let input = @json.parse(text, preserve_number_repr=true)
  assert_eq(query.apply(input), [[["y", "x", "z"], ["y", "x"], [1, 2]]])
}

///|
test "filter literals compare exactly at both signs and across equivalent scales" {
  let source =
    #|[9007199254740993 > 9007199254740992,
    #| -9007199254740993 < -9007199254740992,
    #| 9.007199254740993e15 == 9007199254740993.00,
    #| 1.00000000000000001 > 1,
    #| 1.000 == 1]
  let query = @engine.compile(source)
  assert_eq(query.apply(null), [[true, true, true, true, true]])
}

///|
test "array searches and membership compare decimal values parsed by fromjson" {
  let source =
    #|fromjson | [index(9007199254740992), rindex(9007199254740993),
    #| indices(9007199254740993.00), ([.[0]] | contains([9007199254740992])),
    #| ([.[1]] | inside([9007199254740993])), contains([9007199254740993.0])]
  let input = Json::string("[9007199254740993,9007199254740992]")
  assert_eq(@engine.compile(source).apply(input), [
    [1, 0, [0], false, false, true],
  ])
}

///|
async test "complete shared jq adapter corpus preserves independent expectations" {
  let value = @json.parse(@fs.read_text("engine/fixtures/adapter.json"))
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
