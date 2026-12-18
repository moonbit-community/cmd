///|
test "wide extended entries locate names after unordered strings and skip canceled values" {
  // One boolean, one 32-bit number, three strings. Offsets for values
  // are relative to the whole table, offsets for names start after a\0.
  let header = b"\x1e\x02\x02\x00\x00\x00\x00\x00\x00\x00\x00\x00x\x00"
  let counts = b"\x01\x00\x01\x00\x03\x00\x07\x00\x0f\x00"
  let values = b"\x01\x00\x02\x00\x01\x00\x03\x00\x00\x00\xfe\xff"
  let names = b"\x00\x00\x02\x00\x04\x00\x06\x00\x08\x00"
  let table = b"bb\x00a\x00B\x00N\x00X\x00Y\x00Z\x00"
  let entry = decode(header + counts + values + names + table)
  assert_eq(entry.get_bool("B"), Some(true))
  assert_eq(entry.get_num("N"), Some(65538))
  assert_eq(entry.get_str("X"), Some(b"a"))
  assert_eq(entry.get_str("Y"), Some(b"bb"))
  assert_eq(entry.ext_canceled_strings, ["Z"])
}

///|
test "truncated tables and invalid extended offsets fail before rewriting names" {
  // A valid base followed by a single extended string and its name.
  let header = b"\x1a\x01\x02\x00\x00\x00\x00\x00\x00\x00\x00\x00x\x00"
  let entry = header + b"\x00\x00\x00\x00\x01\x00\x02\x00\x04\x00"
  for
    invalid in [
      b"\x1a",
      entry,
      entry + b"\x04\x00\x00\x00v\x00N\x00",
      entry + b"\x00\x00\x00\x00abcd",
      entry + b"\x00\x00\x02\x00v\x00N\x00",
      entry + b"\xff\xff\x04\x00N\x00M\x00",
    ] {
    try decode(invalid) catch {
      _ => ()
    } noraise {
      _ => fail("accepted invalid terminal data")
    }
  }
}
