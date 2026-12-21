///|
test "Linux boot seconds come from the btime record and malformed data fails" {
  assert_eq(
    boot_seconds("cpu 2 3\nbtime 1735678000\nprocesses 90\n"),
    1735678000L,
  )
  for invalid in ["cpu 2 3\n", "btime invalid\n"] {
    try boot_seconds(invalid) catch {
      _ => ()
    } noraise {
      _ => fail("invalid boot time accepted")
    }
  }
}

///|
test "procps pretty uptime includes zero minutes after a full unit" {
  assert_eq(pretty(5.1), "up 0 minutes")
  assert_eq(pretty(3600.0), "up 60 minutes")
  assert_eq(pretty(3600.1), "up 1 hour, 0 minutes")
  assert_eq(pretty(90061.5), "up 1 day, 1 hour, 1 minute")
}
