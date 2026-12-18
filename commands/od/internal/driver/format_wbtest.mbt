///|
test "od duplicate rows and skip limit preserve absolute address" {
  let state = settings(
    @args.parse(["-t", "x1", "-j", "2", "-N", "4", "-w4"], [
      @args.option("format", short='t'),
      @args.option("skip-bytes", short='j'),
      @args.option("read-bytes", short='N'),
      @args.option("width", short='w'),
    ]),
  )
  assert_eq(state.feed(b"xxab"), "")
  assert_eq(state.feed(b"cdyz"), "0000002 61 62 63 64\n")
  assert_eq(state.offset, 6L)
  assert_eq(state.remaining, Some(0L))
  let repeated = settings(
    @args.parse(["-t", "x1", "-w4"], [
      @args.option("format", short='t'),
      @args.option("width", short='w'),
    ]),
  )
  assert_eq(repeated.feed(b"abcdabcdabcd"), "0000000 61 62 63 64\n*\n")
  assert_eq(repeated.offset, 12L)
}
