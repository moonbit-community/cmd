///|
// GNU truncates fractional seconds toward negative infinity at nanosecond precision.
fn fraction_ns(digits : StringView, negative~ : Bool) -> Int32 {
  let mut value = 0
  for i in 0..<9 {
    value = value * 10
    if i < digits.length() {
      value += digits[i].to_int() - 48
    }
  }
  if negative && digits.length() > 9 && digits[9:].iter().any(c => c != '0') {
    value + 1
  } else {
    value
  }
}

///|
/// Parse decimal seconds after @ into whole seconds and a nonnegative
/// nanosecond offset. Round toward negative infinity.
pub fn parse(raw : StringView) -> (Int64, Int32) raise {
  let space = " \t\r\n\u000b\u000c"
  let raw = raw.trim(chars=space)
  let negative = raw.has_prefix("-")
  let number = if negative || raw.has_prefix("+") {
    raw[1:].trim_start(chars=space)
  } else {
    raw
  }
  let (whole, nanos) = lexmatch number with longest {
    (re"^[0-9]+" as whole) + re"[.,]" + (re"[0-9]+$" as fraction) =>
      (whole, fraction_ns(fraction, negative~))
    re"^[0-9]+$" as whole => (whole, 0)
    _ => fail("invalid epoch seconds")
  }
  let digits = whole.trim_start(chars="0")
  let seconds = if digits.is_empty() {
    0L
  } else if negative {
    @string.parse_int64("-" + digits.to_owned(), radix=10)
  } else {
    @string.parse_int64(digits, radix=10)
  }
  if !negative || nanos == 0 {
    return (seconds, nanos)
  }
  guard seconds > -9223372036854775808L else { fail("epoch out of range") }
  (seconds - 1L, 1000000000 - nanos)
}
