///|
/// UTF-8 bytes occupied by an argument, including its terminating NUL.
/// This is argv payload accounting, not a platform ARG_MAX or environment limit.
pub fn argument_bytes(argument : String) -> Int64 {
  let mut size = 1L
  for ch in argument {
    size += match ch {
      '\u0000'..<'\u0080' => 1L
      '\u0080'..<'\u0800' => 2L
      '\u0800'..<'\u{10000}' => 3L
      _ => 4L
    }
  }
  size
}

///|
/// Sum argv payload bytes. Callers can retain the sum while extending a batch.
pub fn arguments_bytes(arguments : ArrayView[String]) -> Int64 {
  let mut size = 0L
  for argument in arguments {
    size += argument_bytes(argument)
  }
  size
}
