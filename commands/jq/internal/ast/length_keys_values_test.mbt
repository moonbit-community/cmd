///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
test "length/keys/values coverage and mismatches" {
  json_inspect(coverage_eval("length", "{\"a\": 1, \"b\": 2}"), content=[2])
  json_inspect(coverage_eval("length", "null"), content=[0])
  assert_coverage_eval_error("length", "true")
  json_inspect(coverage_eval("keys", "[10, 20]"), content=[[0, 1]])
  json_inspect(coverage_eval("values", "{\"a\": 1, \"b\": 2}"), content=[
    { "a": 1, "b": 2 },
  ])
  json_inspect(coverage_eval("values", "true"), content=[true])
  assert_coverage_eval_error("keys", "true")
}
