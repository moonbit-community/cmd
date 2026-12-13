///|
test "strings accepts decimal, octal and hexadecimal radix selectors" {
  assert_eq(parse_radix("x"), Some(16))
  assert_eq(parse_radix("d"), Some(10))
  assert_eq(parse_radix("o"), Some(8))
  assert_eq(parse_radix("b"), None)
}

///|
async test "the 2000th response argument fails even when the paths are missing" {
  let args = Array::make(2000, "@")
  assert_eq(expand_response_files(args[:1999]).length(), 1999)
  try expand_response_files(args) catch {
    Failure(message) =>
      assert_eq(message, "error: too many @-files encountered")
    error => raise error
  } noraise {
    _ => fail("expected the 2000th @ argument to stop expansion")
  }
}
