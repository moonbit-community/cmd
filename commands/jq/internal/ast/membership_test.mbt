///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
test "contains/inside/has on arrays and objects" {
  json_inspect(coverage_eval("contains(2)", "[1, 2, 3]"), content=[true])
  json_inspect(coverage_eval("contains(\"a\")", "{\"a\": 1}"), content=[true])
  json_inspect(coverage_eval("\"a\" | inside({\"a\": 1})", "null"), content=[
    true,
  ])
  json_inspect(coverage_eval("[1, 2] | inside([2, 1, 3])", "null"), content=[
    true,
  ])
  json_inspect(coverage_eval("[1, 9] | inside([2, 1, 3])", "null"), content=[
    false,
  ])
  json_inspect(coverage_eval("has(1)", "[10, 20]"), content=[true])
  json_inspect(coverage_eval("has(-1)", "[10, 20]"), content=[false])
  json_inspect(coverage_eval("has(2)", "[10, 20]"), content=[false])
  json_inspect(coverage_eval("try has(\"1\") catch .", "[10,20]"), content=[
    "Cannot check whether array has a string key",
  ])
}
