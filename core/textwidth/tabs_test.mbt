///|
test "tab stops distinguish periodic aligned and relative continuation" {
  for
    (values, column, expected) in (
      [
        ([], 0L, Some(8L)),
        ([], 8L, Some(16L)),
        (["4"], 4L, Some(8L)),
        (["4", "10"], 4L, Some(10L)),
        (["4", "10"], 10L, None),
        (["4,10,/8"], 10L, Some(16L)),
        (["4,10,+8"], 10L, Some(18L)),
        (["4,10,/8"], 25L, Some(32L)),
        (["4,10,+8"], 25L, Some(26L)),
        (["+4"], 5L, Some(8L)),
        (["/8"], 8L, Some(16L)),
        (["+8"], 8L, Some(16L)),
        (["4", "6,+8"], 6L, Some(14L)),
        (["4,+0"], 4L, Some(8L)),
        (["4,/0"], 4L, Some(8L)),
        (["2147483648"], 0L, Some(2147483648L)),
        (["9223372036854775807"], 0L, Some(9223372036854775807L)),
      ] : Array[(Array[String], Int64, Int64?)]) {
    assert_eq(
      @textwidth.TabStops::parse(values[:], default_width=8).next(column),
      expected,
    )
  }
}

///|
test "a stop lookup is independent of earlier columns and option boundaries" {
  let stops = @textwidth.TabStops::parse(["2,5,+4", "9,12"], default_width=8)
  for
    (column, next) in [
      (12L, 16L),
      (4L, 5L),
      (5L, 9L),
      (1L, 2L),
      (11L, 12L),
      (20L, 24L),
    ] {
    assert_eq(stops.next(column), Some(next))
  }
}

///|
test "tab stop validation preserves diagnostics and overflow rejection" {
  for
    (value, message) in [
      ("4,+8,12", "'+' specifier only allowed with the last value"),
      ("4,/8,+4", "'/' specifier is mutually exclusive with '+'"),
      ("0", "tab size cannot be 0"),
      ("4,4", "tab sizes must be ascending"),
      ("4,+8,/8", "'/' specifier is mutually exclusive with '+'"),
      ("4+2", "'+' specifier not at start of number: '+2'"),
      ("4x", "tab size contains invalid character(s): 'x'"),
      ("9223372036854775808", "tab stop is too large '9223372036854775808'"),
    ] {
    try @textwidth.TabStops::parse([value], default_width=8) catch {
      @textwidth.TabError(actual) => assert_eq(actual, message)
    } noraise {
      _ => fail("invalid tab stops must fail")
    }
  }
  try @textwidth.TabStops::parse(["4,+8", "6,+8"], default_width=8) catch {
    @textwidth.TabError(message) =>
      assert_eq(message, "'+' specifier only allowed with the last value")
  } noraise {
    _ => fail("a second relative interval must fail")
  }
  for values in [[], ["4,8"], ["4,+8"]] {
    try
      @textwidth.TabStops::parse(values[:], default_width=8).next(
        9223372036854775807L,
      )
    catch {
      @textwidth.TabError(message) =>
        assert_eq(message, "input line is too long")
    } noraise {
      _ => fail("column overflow must fail")
    }
  }
}

///|
test "tab stop parsing uses the caller default only for an unspecified interval" {
  assert_eq(@textwidth.TabStops::parse([], default_width=3).next(4L), Some(6L))
  assert_eq(
    @textwidth.TabStops::parse(["5"], default_width=3).next(4L),
    Some(5L),
  )
  try @textwidth.TabStops::parse([], default_width=0) catch {
    @textwidth.TabError(message) =>
      assert_eq(message, "tab size must be positive")
  } noraise {
    _ => fail("a default interval must advance the column")
  }
}
