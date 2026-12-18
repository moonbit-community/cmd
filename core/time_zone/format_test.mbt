///|
test "calendar and ISO years agree with GNU date around year zero and New Year" {
  for
    (second, expected) in [
      (-68447071739L, "-200-12-31|-2 12/31/00 Wed 365 3 3 52 52 -199 01 01"),
      (-65354428800L, "-101-01-01|-1 01/01/01 Sun 001 7 0 01 00 -102 02 52"),
      (-62198755200L, "-001-01-01|-0 01/01/01 Fri 001 5 5 00 00 -002 02 53"),
      (-62167219200L, "0000-01-01|00 01/01/00 Sat 001 6 6 00 00 -001 01 52"),
      (1609459200L, "2021-01-01|20 01/01/21 Fri 001 5 5 00 00 2020 20 53"),
      (1709164800L, "2024-02-29|20 02/29/24 Thu 060 4 4 08 09 2024 24 09"),
    ] {
    assert_eq(
      @time_zone.format(
        @time.unix(second),
        "%F|%C %D %a %j %u %w %U %W %G %g %V",
      ),
      expected,
    )
  }
}

///|
test "format preserves Unicode, fractional digits and signed subminute offsets" {
  let zone = @time.fixed_zone("west", -30)
  let value = @time.unix(-1L, zone~, nanosecond=12345678)
  assert_eq(
    @time_zone.format(
      value,
      "🌙%s.%N %0N %3N %12N %Z %z %:z %::z %:::z %💠 %% %",
      abbreviation="ABC",
    ),
    "🌙-1.012345678 012345678 012 012345678000 ABC -0000 -00:00 -00:00:30 -00:00:30 %💠 % %",
  )
  assert_eq(@time_zone.format(@time.unix(0L), "%:::z"), "+00")
  assert_eq(@time_zone.format(value, "%1000000N").length(), 1000000)
  for
    (text, expected) in [
      ("%1000001N", "fractional width out of range"),
      ("%::::z", "unsupported offset directive"),
      ("%3Y", "unsupported format directive or modifier: %3"),
      ("%_d", "unsupported format directive or modifier: %_"),
    ] {
    try @time_zone.format(value, text) catch {
      @time_zone.FormatError(message) => assert_eq(message, expected)
    } noraise {
      _ => fail("accepted " + text)
    }
  }
}
