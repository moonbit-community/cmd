///|
fn usage_error(message : String) -> DiffError {
  DiffError(message + "\ndiff: Try 'diff --help' for more information.")
}

///|
// GNU parses these counts with strtoimax. Positive overflow saturates before
// the option-specific bound is applied.
fn decimal_argument(raw : String) -> Int64? {
  if raw.is_empty() {
    return Some(0L)
  }
  let value = raw.trim_start(chars=" \t\r\n\u000b\u000c")
  let negative = value.has_prefix("-")
  let digits = if negative || value.has_prefix("+") { value[1:] } else { value }
  guard !digits.is_empty() && digits.iter().all(c => c is ('0'..<='9')) else {
    return None
  }
  if negative && !digits.iter().all(c => c == '0') {
    return None
  }
  Some(
    @string.parse_int64(digits, radix=10) catch {
      _ => 9223372036854775807L
    },
  )
}
