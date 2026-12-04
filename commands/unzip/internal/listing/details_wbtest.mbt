///|
test "the last modern timestamp overrides obsolete fields and observes the DOS date at 2038" {
  let old = b"\x55\x58\x08\x00\x00\x00\x00\x00\x07\x00\x00\x00"
  let ut = b"\x55\x54\x05\x00\x01\x0b\x00\x00\x00"
  let next = b"\x55\x54\x05\x00\x01\x00\x00\x00\x80"
  assert_eq(unix_mtime(old, 0), Some(7L))
  assert_eq(unix_mtime(ut + old, 0), Some(11L))
  assert_eq(unix_mtime(old + ut + next, 0x7431), None)
  assert_eq(unix_mtime(old + ut + next, 0x7432), Some(2147483648L))
  assert_eq(unix_mtime(ut + b"\x55\x54\x01\x00\x00", 0), None)
}
