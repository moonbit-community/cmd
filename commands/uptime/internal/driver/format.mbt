///|
fn boot_seconds(stat : String) -> Int64 raise {
  for line in stat.split("\n") {
    if line.strip_prefix("btime ") is Some(value) {
      return @string.parse_int64(value.trim())
    }
  }
  raise Failure::Failure("Linux procfs did not report the boot time")
}

///|
fn pretty(seconds : Double) -> String {
  // procps-ng 4.0.4 only advances a unit when the remainder exceeds it.
  let mut remaining = seconds
  let parts = []
  for
    (unit, size) in [
      ("decade", 315360000.0),
      ("year", 31536000.0),
      ("week", 604800.0),
      ("day", 86400.0),
      ("hour", 3600.0),
      ("minute", 60.0),
    ] {
    if remaining > size {
      let count = (remaining / size).to_int()
      remaining -= count.to_double() * size
      parts.push(
        count.to_string() + " " + unit + (if count == 1 { "" } else { "s" }),
      )
    } else if unit == "minute" && remaining < 60.0 {
      parts.push("0 minutes")
    }
  }
  "up " + parts.join(", ")
}
