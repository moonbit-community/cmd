///|
test "POSIX offsets, fractional-hour zones and future DST" {
  let winter = 2524653296L // 2050-01-01 12:34:56 UTC
  let summer = 2540289600L // 2050-07-01 12:00:00 UTC
  for
    (text, instant, seconds, name) in [
      ("UTC0", 0L, 0, "UTC"),
      ("GMT0", 0L, 0, "GMT"),
      ("<+0545>-5:45", 0L, 20700, "+0545"),
      ("EST5EDT,M3.2.0,M11.1.0", winter, -18000, "EST"),
      ("EST5EDT,M3.2.0,M11.1.0", summer, -14400, "EDT"),
      ("AEST-10AEDT,M10.1.0,M4.1.0/3", winter, 39600, "AEDT"),
      ("AEST-10AEDT,M10.1.0,M4.1.0/3", summer, 36000, "AEST"),
    ] {
    let zone = from_rules(parse_rules(text))
    assert_eq(zone.at_unix(instant).offset().seconds(), seconds)
    assert_eq(zone.abbreviation(instant), name)
  }
}

///|
test "malformed POSIX rules reject names, offsets and incomplete seasons" {
  for
    text in [
      "UTC", "A0", "ABC25", "ABC1:60", "EST5EDT", "EST5EDT,M13.2.0,M11.1.0", "EST5EDT,J0,J365",
      "ABC0garbage", "ABC0DEF,365/168,5", "ABC0DEF,J60,J301x", "ABC0DEF,366,1",
    ] {
    try parse_rules(text) catch {
      _ => ()
    } noraise {
      _ => fail("invalid POSIX TZ was accepted")
    }
  }
}

///|
test "recurring DST still resolves both ends of the calendar" {
  for text in ["ABC0DEF,M3.2.0,M11.1.0", "ABC0DEF,J60,J300"] {
    let zone = from_rules(parse_rules(text))
    for year in [-9999, 9999] {
      for (month, name) in [(1, "ABC"), (7, "DEF"), (12, "ABC")] {
        let plain = @time.PlainTime::from_second_of_day(43200).at_date(
          @time.PlainDate::of(year, month, 15),
        )
        let instant = zone.at_local(plain)
        assert_eq(zone.abbreviation(instant.to_unix_second()), name)
        assert_eq(instant.to_plain_date_time(), plain)
      }
    }
  }
}

///|
test "Julian days skip February 29 while zero-based ordinals include it" {
  for (rule, day) in [("J60", "2024-03-01"), ("59", "2024-02-29")] {
    let zone = from_rules(parse_rules("ABC0DEF," + rule + "/0,J300"))
    let start = timestamp(day + "T00:00:00")
    assert_eq(zone.abbreviation(start - 1L), "ABC")
    assert_eq(zone.abbreviation(start), "DEF")
  }
}

///|
test "signed transition clocks can move a season across two year boundaries" {
  let zone = from_rules(parse_rules("ABC0DEF,J365/167,J1/120"))
  // The season starting on day 365 of 2022 starts in January 2023,
  // after that year's end rule, so it lasts into January 2024.
  let end = timestamp("2024-01-05T23:00:00")
  let start = timestamp("2024-01-06T23:00:00")
  assert_eq(zone.abbreviation(end - 1L), "DEF")
  assert_eq(zone.abbreviation(end), "ABC")
  assert_eq(zone.abbreviation(start - 1L), "ABC")
  assert_eq(zone.abbreviation(start), "DEF")
}
