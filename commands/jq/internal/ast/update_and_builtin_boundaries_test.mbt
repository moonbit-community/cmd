///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
test "update operator deep branches" {
  json_inspect(coverage_eval(".[0] |= . + 1", "{\"a\":1}"), content=[{ "a": 1 }])
  json_inspect(coverage_eval(".a.b |= . + 1", "{}"), content=[
    { "a": { "b": 1 } },
  ])
  json_inspect(coverage_eval(".a.b |= . + 1", "1"), content=[1])
  json_inspect(
    coverage_eval("(.foo | .bar) |= . + 1", "{\"foo\":{\"bar\":1}}"),
    content=[{ "foo": { "bar": 2 } }],
  )
  json_inspect(coverage_eval("(empty | .bar) |= . + 1", "{\"bar\":1}"), content=[
    { "bar": 1 },
  ])
  // `length` is not a path expression, so jq rejects updating it.
  assert_coverage_eval_error("length |= empty", "{\"a\":1}")
  assert_coverage_eval_error("length |= 3", "[1,2]")
  json_inspect(coverage_eval("empty |= 1", "{\"a\":1}"), content=[{ "a": 1 }])
}

///|
test "contains, inside, has, in fallbacks" {
  json_inspect(coverage_eval("contains(\"a\")", "1"), content=[false])
  json_inspect(coverage_eval("inside(empty)", "\"a\""), content=[])
  json_inspect(coverage_eval("inside(\"abc\")", "\"b\""), content=[true])
  json_inspect(coverage_eval("inside(\"abc\")", "1"), content=[false])
  json_inspect(coverage_eval("try has(\"a\") catch .", "1"), content=[
    "Cannot check whether number has a string key",
  ])
  json_inspect(coverage_eval("in(empty)", "\"a\""), content=[])
  json_inspect(coverage_eval("try in({\"a\":1}) catch .", "1"), content=[
    "Cannot check whether object has a number key",
  ])
  json_inspect(coverage_eval("try in([1,2]) catch .", "\"a\""), content=[
    "Cannot check whether array has a string key",
  ])
  json_inspect(coverage_eval("try in(1) catch .", "\"a\""), content=[
    "Cannot check whether number has a string key",
  ])
}

///|
test "getpath, while, delpaths edges" {
  json_inspect(coverage_eval("getpath([1])", "[0]"), content=[null])
  json_inspect(coverage_eval("while(. < 2; empty)", "1"), content=[1])
  json_inspect(coverage_eval("delpaths([[1,2]])", "\"x\""), content=["x"])
}

///|
test "builtin mismatch errors" {
  assert_coverage_eval_error("to_entries", "1")
  assert_coverage_eval_error("map_values(.)", "1")
  assert_coverage_eval_error("unique_by(.)", "1")
  assert_coverage_eval_error("transpose", "1")
  assert_coverage_eval_error("range(1; \"x\"; 1)", "null")
  assert_coverage_eval_error("1 % 0", "null")
}

///|
test "foreach, min_by, transpose, implode" {
  json_inspect(coverage_eval("foreach .[] as $x (empty; . + $x)", "[1, 2]"), content=[])
  json_inspect(coverage_eval("min_by(.)", "[2, 1]"), content=[1])
  json_inspect(coverage_eval("transpose", "[[1], 2]"), content=[[[1]]])
  json_inspect(coverage_eval("implode", "[97, \"x\"]"), content=["a"])
}
