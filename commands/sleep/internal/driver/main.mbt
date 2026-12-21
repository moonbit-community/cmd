///|
/// Parse one operand into seconds: a nonnegative (possibly fractional)
/// number with an optional s/m/h/d suffix.
fn parse_duration(text : String) -> Double? {
  let (number, multiplier) = match text {
    [.. rest, 's'] => (rest, 1.0)
    [.. rest, 'm'] => (rest, 60.0)
    [.. rest, 'h'] => (rest, 3600.0)
    [.. rest, 'd'] => (rest, 86400.0)
    _ => (text, 1.0)
  }
  // Reject a leading minus up front (so "-1e-9999" cannot underflow to an
  // accepted -0.0) and MoonBit digit separators like "1_0", which the
  // conventional sleep grammar does not allow.
  if number is ['-', ..] || number.contains("_") {
    return None
  }
  let value = @string.parse_double(number) catch { _ => return None }
  if value >= 0.0 {
    Some(value * multiplier)
  } else {
    None
  }
}

///|
pub async fn run_main() -> Unit {
  let raw_args = @env.args()[1:]
  let args = match raw_args {
    ["--", .. rest] => rest
    _ => raw_args
  }
  if args.length() > 0 && metadata_option_matches("help", args[0]) {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if args is [arg] && metadata_option_matches("version", arg) {
    @stdio.stdout.text.write("sleep \{MODULE_VERSION}\n")
    return
  }
  if args.is_empty() {
    @stdio.stderr.text.write("sleep: missing operand\n\n" + metadata_help())
    @env.exit(1)
    return
  }
  let mut seconds = 0.0
  for arg in args {
    guard parse_duration(arg) is Some(duration) else {
      let hint = if arg.has_prefix("--") && !(raw_args is ["--", ..]) {
        "Try 'sleep --help' for more information.\n"
      } else {
        ""
      }
      @stdio.stderr.text.write(
        "sleep: invalid time interval: '\{arg}'\n" + hint,
      )
      @env.exit(1)
      return
    }
    seconds += duration
  }
  // @async.sleep takes milliseconds in an Int; round up so sleep never
  // waits less than requested, and clamp absurd durations.
  let ms = (seconds * 1000.0).ceil()
  let clamped = if ms > 2147483647.0 { 2147483647 } else { ms.to_int() }
  if clamped > 0 {
    @async.sleep(clamped)
  }
}
