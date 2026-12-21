///|
async fn expand_bytes(
  data : Bytes,
  initial_only : Bool,
  stops : TabStops,
) -> Bytes {
  let input = @io.MemoryReader(writer => writer.write(data))
  defer input.close()
  let state : Expansion = {
    stops,
    initial_only,
    profile: CBytes,
    column: 0L,
    convert: true,
  }
  let result = @io.MemoryReader(writer => state.copy(input, writer))
  defer result.close()
  result.read_all()
}

///|
async test "expand converts tabs at default and explicit stops" {
  assert_eq(expand_bytes(b"a\tb\n", false, parse_tabs([])), b"a       b\n")
  assert_eq(
    expand_bytes(b"1234\tX\t\n", false, parse_tabs(["4,10"])),
    b"1234      X \n",
  )
}

///|
async test "expand initial mode preserves tabs after content" {
  assert_eq(
    expand_bytes(b"\t\tA\tB\n", true, parse_tabs([])),
    b"                A\tB\n",
  )
}

///|
async test "expand absolute and relative repeating tails use distinct grids" {
  assert_eq(
    expand_bytes(b"a\tb\t\tc\n", false, parse_tabs(["4,6,/8"])),
    b"a   b   c\n",
  )
  assert_eq(
    expand_bytes(b"a\tb\t\tc\n", false, parse_tabs(["4,6,+8"])),
    b"a   b         c\n",
  )
}

///|
async test "expand repeated tab lists accumulate and retain zero suffix semantics" {
  assert_eq(
    expand_bytes(b"a\tb\t\tc\n", false, parse_tabs(["4", "6,+8"])),
    b"a   b         c\n",
  )
  for suffix in ["4,+0", "4,/0"] {
    assert_eq(
      expand_bytes(b"a\tb\t\tc\n", false, parse_tabs([suffix])),
      b"a   b       c\n",
    )
  }
}

///|
async test "expand backspace and carriage return track byte columns" {
  assert_eq(
    expand_bytes(b"abc\b\tX\r\tY\n", false, parse_tabs(["4,6,/8"])),
    b"abc\b  X\r  Y\n",
  )
  assert_eq(
    expand_bytes(b"abc\b\tX\r\tY\n", false, parse_tabs(["4,6,+8"])),
    b"abc\b  X\r        Y\n",
  )
}
