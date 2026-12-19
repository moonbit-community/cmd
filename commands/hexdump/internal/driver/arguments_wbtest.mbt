///|
test "hexdump clustered colors preserve formats and the operand separator" {
  let parsed = @args.parse(
    ["-CLalways", "-e", "\"%c\"", "-L", "--", "-L"],
    option_specs(),
  )
  assert_eq(parsed.order, ["canonical", "color", "format", "color"])
  assert_eq(parsed.occurrences["color"], [Some("always"), None])
  assert_eq(parsed.values("format"), ["\"%c\""])
  assert_eq(parsed.operands, ["-L"])
}
