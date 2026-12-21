///|
test "hex and quote conversions retain the sign of special values" {
  let result = render("[%a][%q][%a][%+a][% a][%A]", [
    "0", "two words", "1.5", "nan", "-nan", "-nan",
  ])
  assert_eq(result.out, b"[0x0p+0]['two words'][0xcp-3][+nan][-nan][-NAN]")
  assert_false(result.exit_error)
  assert_true(result.messages.is_empty())
}

///|
test "a fatal format error preserves earlier output and diagnostics" {
  let result = render("%d:%10q", ["bad", "unused"])
  assert_eq(result.out, b"0:")
  assert_eq(result.messages, [
    "printf: 'bad': expected a numeric value", "printf: %10q: invalid conversion specification",
  ])
  assert_true(result.exit_error)
}
