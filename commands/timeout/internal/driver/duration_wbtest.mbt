///|
test "deadlines round up to whole milliseconds and stay in timer range" {
  assert_eq(duration("0"), 0)
  assert_eq(duration("0.0001s"), 1)
  assert_eq(duration("1.5m"), 90000)
  assert_eq(duration("2147483647ms"), 2147483647)
  for raw in ["-1", "1ss", "NaN", "2147483648ms"] {
    try duration(raw) catch {
      Failure(message) => assert_eq(message, "invalid duration: " + raw)
    } noraise {
      _ => fail("accepted duration " + raw)
    }
  }
}
