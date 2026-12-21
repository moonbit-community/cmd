///|
/// The caller supplies accepted suffixes in precedence order.
pub fn parse_count(
  text : String,
  suffixes : ArrayView[(String, Int64)],
) -> Int64 raise Failure {
  if text.is_empty() || text.has_prefix("-") {
    raise Failure("invalid byte count '\{text}'")
  }
  let mut digits = text[:]
  let mut multiplier = 1L
  for (suffix, factor) in suffixes {
    if text.strip_suffix(suffix) is Some(body) {
      digits = body
      multiplier = factor
      break
    }
  }
  let (digits, radix) = match digits {
    ['0', 'x' | 'X', .. rest] => (rest, 16)
    ['0', _, ..] => (digits, 8)
    _ => (digits, 10)
  }
  let value = @string.parse_int64(digits, radix~) catch {
    _ => raise Failure("invalid byte count '\{text}'")
  }
  if multiplier <= 0 || value < 0 || value > 9223372036854775807L / multiplier {
    raise Failure("byte count out of range")
  }
  value * multiplier
}
