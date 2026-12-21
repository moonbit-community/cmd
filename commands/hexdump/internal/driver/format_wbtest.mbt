///|
test "hexdump squeezing spans feed boundaries" {
  let program = @format.finish_program([Builtin("canonical")])
  let rows = @dump.Rows::new(
    program.block_size,
    skip=0L,
    remaining=None,
    verbose=false,
  )
  let render = (out, data, offset) => render_row(program, out, data, offset)
  assert_eq(rows.feed(b"01234567", render), b"")
  assert_eq(
    rows.feed(b"89abcdef0123456789abcdef0123456789abcdef", render),
    b"00000000  30 31 32 33 34 35 36 37  38 39 61 62 63 64 65 66  |0123456789abcdef|\n*\n",
  )
  assert_eq(rows.offset, 48L)
}
