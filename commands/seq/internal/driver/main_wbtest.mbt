///|
test "seq decimal precision boundary rejects before evaluation" {
  let n0 = parse_decimal("1e4096")
  assert_eq(render_decimal(n0.coefficient, n0.scale).length(), 4097)
  let n1 = parse_decimal("1e-4096")
  assert_eq(render_decimal(n1.coefficient, n1.scale).length(), 4098)
  for input in ["1e4097", "1e-4097", "1".repeat(4097)] {
    try parse_decimal(input) catch {
      _ => ()
    } noraise {
      _ => fail("documented precision boundary must reject")
    }
  }
}
