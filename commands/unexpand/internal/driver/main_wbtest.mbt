///|
test "unexpand converts leading and all blanks" {
  assert_eq(
    unexpand_bytes(b"        x\n", false, false, parse_tabs([])),
    b"\tx\n",
  )
  assert_eq(
    unexpand_bytes(b"x        y\n", true, false, parse_tabs([])),
    b"x\t y\n",
  )
}

///|
test "unexpand first-only and explicit stops" {
  assert_eq(
    unexpand_bytes(b"        x        y\n", true, true, parse_tabs([])),
    b"\tx        y\n",
  )
  assert_eq(
    unexpand_bytes(b"          x\n", true, false, parse_tabs(["4,10"])),
    b"\t\tx\n",
  )
}

///|
test "unexpand absolute and relative tails preserve blank columns" {
  assert_eq(
    unexpand_bytes(b"        a        b\n", true, false, parse_tabs(["4,6,/8"])),
    b"\t\t\ta\t b\n",
  )
  assert_eq(
    unexpand_bytes(b"        a        b\n", true, false, parse_tabs(["4,6,+8"])),
    b"\t\t  a\t   b\n",
  )
  assert_eq(
    unexpand_bytes(b"        a        b\n", true, false, parse_tabs(["4,8"])),
    b"\t\ta        b\n",
  )
}

///|
test "unexpand first-only overrides explicit and implicit all" {
  assert_eq(
    unexpand_bytes(b"        a        b\n", true, true, parse_tabs(["4,+8"])),
    b"\t    a        b\n",
  )
  assert_eq(
    unexpand_bytes(b"        a        b\n", true, false, parse_tabs(["4,+8"])),
    b"\t    a\t     b\n",
  )
}

///|
test "unexpand pending blanks preserve isolated spaces and existing tabs" {
  assert_eq(
    unexpand_bytes(b"1234567 x\n", true, false, parse_tabs([])),
    b"1234567 x\n",
  )
  assert_eq(
    unexpand_bytes(b"1234567  x\n", true, false, parse_tabs([])),
    b"1234567\t x\n",
  )
  assert_eq(
    unexpand_bytes(b"abc\b\tX\r\tY\n", true, false, parse_tabs(["4,6,+8"])),
    b"abc\b\tX\r\tY\n",
  )
}

///|
test "unexpand rejects a following character after the largest representable tab stop" {
  let overflow = try {
    ignore(
      unexpand_bytes(b"\tX", true, false, parse_tabs(["9223372036854775807"])),
    )
    "accepted"
  } catch {
    TabError(message) => message
  }
  assert_eq(overflow, "input line is too long")
}
