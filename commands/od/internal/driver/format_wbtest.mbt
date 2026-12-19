///|
test "od skip and limit apply across chunks and stop before the next row" {
  let parsed = @args.parse(
    ["-t", "x1", "-j", "2", "-N", "4", "-w4"],
    option_specs(),
  )
  guard settings(parsed).dump(parsed) is (_, Rows(rows, render), _) else {
    fail("expected numeric output")
  }
  assert_eq(rows.feed(b"xxab", render), b"")
  assert_eq(rows.feed(b"cdyz", render), b"0000002 61 62 63 64\n")
  assert_eq(rows.offset, 6L)
  assert_eq(rows.remaining, Some(0L))
}

///|
test "od bare options reset earlier values without consuming file operands" {
  let parsed = @args.parse(
    ["-w4", "-w", "-S5", "--strings", "input"],
    option_specs(),
  )
  let config = settings(parsed)
  assert_eq(config.width, 32)
  guard config.dump(parsed) is (files, Strings(strings), _) else {
    fail("expected strings")
  }
  assert_eq(files, ["input"])
  assert_eq(strings.minimum, 3L)
}
