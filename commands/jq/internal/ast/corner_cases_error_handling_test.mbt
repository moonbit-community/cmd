///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Corner case tests for error propagation

///|
test "corner: error in pipeline stops execution" {
  debug_inspect(
    test_query(".x | . * 2", "{}"),
    content=(
      #|"EvalError: InvalidOperation(\"Cannot multiply null and number\")"
    ),
  )
}

///|
test "catch receives the value raised by error" {
  json_inspect(
    coverage_eval("try error(.message) catch .", "{\"message\":\"boom\"}"),
    content=["boom"],
  )
}

///|
test "corner: try with successful operation" {
  debug_inspect(
    test_query("try .x catch \"error\"", "{\"x\":42}"),
    content=(
      #|"Number(42)"
    ),
  )
}
