///|
test "epoch fractions are rounded down at nanosecond precision on both sides of zero" {
  let before = epoch_reference("-0.0000000001")
  assert_eq(before.seconds, -1L)
  assert_eq(before.nanoseconds, 999999999)
  let previous = epoch_reference("-1.9999999999")
  assert_eq(previous.seconds, -2L)
  assert_eq(previous.nanoseconds, 0)
  let after = epoch_reference("+1,0000000019")
  assert_eq(after.seconds, 1L)
  assert_eq(after.nanoseconds, 1)
  let limit = epoch_reference("9223372036854775807.999999999")
  assert_eq(limit.seconds, 9223372036854775807L)
  assert_eq(limit.nanoseconds, 999999999)
}

///|
test "relative day and week counts retain calendar semantics across clock changes" {
  assert_true(relative_time("2 weeks ago") is Some(Shift(days=-14L, ..)))
  assert_true(relative_time("-2 days ago") is Some(Shift(days=2L, ..)))
  assert_true(
    relative_time("48 hours ago") is Some(Shift(seconds=-172800L, ..)),
  )
  assert_true(relative_time("3 mins") is Some(Shift(seconds=180L, ..)))
  assert_true(
    relative_time("last year next month 1 day 2 hours ago")
    is Some(Shift(months=-11L, days=1L, seconds=-7200L)),
  )
}

///|
test "a month past the end of January carries the excess days into March" {
  let current = @time.PlainDateTime::of(2024, 1, 31, hour=12)
  let shifted = shift_date(current, 1L, 0L)
  assert_eq(shifted.month(), 3)
  assert_eq(shifted.day(), 2)
  assert_eq(shifted.hour(), 12)
}
