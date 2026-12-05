///|
test "xargs replaces all markers within each argument" {
  assert_eq(replace_arguments(["pre{}post", "{}"], "{}", "value"), [
    "prevaluepost", "value",
  ])
}

///|
test "xargs maps child outcomes to findutils status classes" {
  assert_eq(child_status(0), 0)
  assert_eq(child_status(1), 123)
  assert_eq(child_status(126), 123)
  assert_eq(child_status(255), 124)
  assert_eq(child_status(-9), 125)
  for status in 1..<=254 {
    assert_eq(combine_status(0, Exited(status)), 123)
  }
  assert_eq(combine_status(0, FailedToLaunch(CommandNotInvokable)), 126)
  assert_eq(combine_status(0, FailedToLaunch(CommandNotFound)), 127)
}
