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
