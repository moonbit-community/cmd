///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
fn parse_failure(query : String) -> Error raise Failure {
  try @parser.parse(query) catch {
    error => error
  } noraise {
    _ => fail("unexpectedly accepted \{query}")
  }
}

///|
test "a bare format marker cannot be used as an expression" {
  assert_true(
    parse_failure("@") is @parser.UnexpectedToken("TAt", "expression"),
  )
}

///|
test "an incomplete then branch requires an expression at EOF" {
  assert_true(
    parse_failure("if .x then") is @parser.UnexpectedToken("TEof", "expression"),
  )
}
