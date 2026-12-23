///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Corner case tests for empty outputs and error handling

///|
test "corner: empty produces no output" {
  debug_inspect(
    test_query("empty", "42"),
    content=(
      #|""
    ),
  )
}

///|
test "corner: empty in array construction" {
  assert_eq(coverage_eval("[1, empty, 2]", "null"), [[1, 2]])
}

///|
test "corner: multiple values with comma" {
  assert_eq(coverage_eval("1, 2, 3", "null"), [1, 2, 3])
}

///|
test "corner: empty array iteration" {
  debug_inspect(
    test_query("[.[] | . * 2]", "[]"),
    content=(
      #|"Array([])"
    ),
  )
}
