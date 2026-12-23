///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Corner case tests for combinations

///|
test "corner: combinations of two arrays" {
  assert_eq(coverage_eval("[[1,2],[3,4]] | combinations", "null"), [
    [1, 3],
    [1, 4],
    [2, 3],
    [2, 4],
  ])
}

///|
test "corner: combinations with empty array" {
  debug_inspect(
    test_query("[[], [1,2]] | combinations", "null"),
    content=(
      #|""
    ),
  )
}

///|
test "corner: combinations of three arrays" {
  assert_eq(coverage_eval("[[1,2],[3],[4,5]] | combinations", "null"), [
    [1, 3, 4],
    [1, 3, 5],
    [2, 3, 4],
    [2, 3, 5],
  ])
}
