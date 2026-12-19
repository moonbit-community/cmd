///|
test "epoch fractions are rounded down at nanosecond precision on both sides of zero" {
  for
    (input, expected) in [
      ("-0.0000000001", (-1L, 999999999)),
      ("-1.9999999999", (-2L, 0)),
      ("+1,0000000019", (1L, 1)),
      ("9223372036854775807.999999999", (9223372036854775807L, 999999999)),
      ("-9223372036854775808", (-9223372036854775808L, 0)),
    ] {
    assert_eq(@epoch.parse(input), expected)
  }
}

///|
test "invalid or overflowing epochs cannot wrap into a valid time" {
  for
    text in [
      "1.", "1.2.3", "0x10", "9223372036854775808", "-9223372036854775808.0000000001",
    ] {
    try @epoch.parse(text) catch {
      _ => ()
    } noraise {
      _ => fail("unexpectedly accepted " + text)
    }
  }
}
