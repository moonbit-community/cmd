///|
test "date formats the Unix epoch in UTC" {
  let value = @time.unix(0L, zone=@time.utc_zone)
  assert_eq(
    @time_zone.format(value, "%Y-%m-%d %H:%M:%S %s %z"),
    "1970-01-01 00:00:00 0 +0000",
  )
}

///|
test "ISO aliases accept an attached precision and leave the next argument alone" {
  let parsed = @args.parse(
    ["-uIseconds", "--iso-8601=date", "-I", "+%s"],
    option_specs(),
  )
  assert_true(parsed.contains("utc"))
  assert_eq(parsed.occurrences["iso"], [Some("seconds"), Some("date"), None])
  assert_eq(parsed.operands, ["+%s"])
}
