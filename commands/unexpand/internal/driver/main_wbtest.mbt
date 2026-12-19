///|
fn unexpand_bytes(
  data : Bytes,
  all : Bool,
  stops : TabStops,
) -> Bytes raise TabError {
  let state = Unexpand::new(stops, all, CBytes)
  let out = @buffer.Buffer()
  let terminated = data.has_suffix(b"\n")
  let end = if terminated { data.length() - 1 } else { data.length() }
  state.line(data[:end], terminated, out)
  state.flush(out)
  out.to_bytes()
}

///|
test "unexpand converts leading and all blanks" {
  assert_eq(unexpand_bytes(b"        x\n", false, parse_tabs([])), b"\tx\n")
  assert_eq(unexpand_bytes(b"x        y\n", true, parse_tabs([])), b"x\t y\n")
}

///|
test "unexpand first-only and explicit stops" {
  assert_eq(
    unexpand_bytes(b"        x        y\n", false, parse_tabs([])),
    b"\tx        y\n",
  )
  assert_eq(
    unexpand_bytes(b"          x\n", true, parse_tabs(["4,10"])),
    b"\t\tx\n",
  )
}

///|
test "unexpand absolute and relative tails preserve blank columns" {
  assert_eq(
    unexpand_bytes(b"        a        b\n", true, parse_tabs(["4,6,/8"])),
    b"\t\t\ta\t b\n",
  )
  assert_eq(
    unexpand_bytes(b"        a        b\n", true, parse_tabs(["4,6,+8"])),
    b"\t\t  a\t   b\n",
  )
  assert_eq(
    unexpand_bytes(b"        a        b\n", true, parse_tabs(["4,8"])),
    b"\t\ta        b\n",
  )
}

///|
test "unexpand pending blanks preserve isolated spaces and existing tabs" {
  assert_eq(
    unexpand_bytes(b"1234567 x\n", true, parse_tabs([])),
    b"1234567 x\n",
  )
  assert_eq(
    unexpand_bytes(b"1234567  x\n", true, parse_tabs([])),
    b"1234567\t x\n",
  )
  assert_eq(
    unexpand_bytes(b"abc\b\tX\r\tY\n", true, parse_tabs(["4,6,+8"])),
    b"abc\b\tX\r\tY\n",
  )
}

///|
test "unexpand rejects a following character after the largest representable tab stop" {
  try unexpand_bytes(b"\tX", true, parse_tabs(["9223372036854775807"])) catch {
    TabError(message) => assert_eq(message, "input line is too long")
  } noraise {
    _ => fail("column overflow was accepted")
  }
}
