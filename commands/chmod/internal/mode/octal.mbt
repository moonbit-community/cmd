///|
/// Parse an unsigned octal permission mode.
fn parse_octal_mode(text : String) -> Int32 raise {
  let digits = text[:]
  if digits.is_empty() {
    fail("empty mode")
  }
  let mut value = 0
  for digit in digits {
    if !(digit is ('0'..<='7')) {
      fail("invalid mode")
    }
    value = value * 8 + digit.to_int() - '0'.to_int()
    if value > 0o7777 {
      fail("mode out of range")
    }
  }
  value
}
