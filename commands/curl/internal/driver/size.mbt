///|
// curl's size suffixes use binary units. The unit determines how many decimal
// places participate in the fraction, which can be smaller than a byte.
fn parse_file_size(raw : String) -> Result[Int64, String] {
  let numeric = "expected a proper numerical parameter"
  let overflow = "too large number"
  let bad_use = "is badly used here"
  let mut end = 0
  while end < raw.length() && raw[end] is ('0'..<='9') {
    end += 1
  }
  if end == 0 {
    return Err(numeric)
  }
  let whole = @string.parse_int64(raw[:end]) catch { _ => return Err(overflow) }
  let mut fraction = 0L
  let mut digits = 0
  if end < raw.length() && raw[end] == '.' {
    end += 1
    let start = end
    while end < raw.length() && raw[end] is ('0'..<='9') {
      end += 1
    }
    digits = end - start
    if digits == 0 {
      return Err(numeric)
    }
    fraction = @string.parse_int64(raw[start:end]) catch {
      _ => return Err(numeric)
    }
  }
  let (unit, places) : (Int64, Int32) = match raw[end:] {
    "" | "b" | "B" if digits == 0 => (1L, 0)
    "k" | "K" => (1024L, 3)
    "m" | "M" => (1048576L, 6)
    "g" | "G" => (1073741824L, 9)
    "t" | "T" => (1099511627776L, 12)
    "p" | "P" => (1125899906842624L, 15)
    _ => return Err(bad_use)
  }
  let extra = if fraction == 0L {
    0L
  } else {
    while digits > places {
      fraction /= 10L
      digits -= 1
    }
    let mut scale = 1L
    for _ in 0..<digits {
      scale *= 10L
    }
    if @int64.MAX_VALUE / unit > fraction {
      unit * fraction / scale
    } else {
      unit / scale * fraction
    }
  }
  if whole > (@int64.MAX_VALUE - extra) / unit {
    Err(overflow)
  } else {
    Ok(whole * unit + extra)
  }
}
