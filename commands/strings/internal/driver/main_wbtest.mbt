///|
test "strings accepts decimal, octal and hexadecimal radix selectors" {
  assert_eq(parse_radix("x"), Some(16))
  assert_eq(parse_radix("d"), Some(10))
  assert_eq(parse_radix("o"), Some(8))
  assert_eq(parse_radix("b"), None)
}
