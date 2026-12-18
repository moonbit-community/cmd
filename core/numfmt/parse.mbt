///|
fn word_at(text : String, index : Int32, word : String) -> Bool {
  if text.length() - index < word.length() {
    return false
  }
  for i in 0..<word.length() {
    // The special spellings consist entirely of ASCII letters.
    if (text[index + i].to_int() | 32) != word[i].to_int() {
      return false
    }
  }
  true
}

///|
fn digits_end(text : String, start : Int32, hex : Bool) -> Int32 {
  let mut i = start
  while i < text.length() {
    match text[i] {
      '0'..<='9' => ()
      'a'..<='f' | 'A'..<='F' if hex => ()
      _ => break
    }
    i += 1
  }
  i
}

///|
fn scan_sign(text : String, start : Int32) -> (Bool, Int32) {
  match text[start:] {
    ['-', ..] => (true, start + 1)
    ['+', ..] => (false, start + 1)
    _ => (false, start)
  }
}

///|
fn scan_exponent(text : String, start : Int32, hex : Bool) -> (Int64, Int32) {
  guard start < text.length() &&
    (if hex { text[start] is ('p' | 'P') } else { text[start] is ('e' | 'E') }) else {
    return (0L, start)
  }
  let (negative, first) = scan_sign(text, start + 1)
  let mut i = first
  let mut exponent = 0L
  while i < text.length() && text[i] is ('0'..<='9') {
    // Beyond four times the largest possible string length, even a hex
    // fraction cannot bring the exponent back into range. Still consume it.
    if exponent < 10_000_000_000L {
      exponent = exponent * 10L + (text[i].to_int() - 48).to_int64()
    }
    i += 1
  }
  if first == i {
    (0L, start)
  } else {
    (if negative { -exponent } else { exponent }, i)
  }
}

///|
/// Parse the C numeric prefix. A zero consumed length means no conversion.
/// The final flag reports overflow or inexact underflow in the chosen profile.
pub fn parse_prefix(text : String, profile : Profile) -> (Value, Int32, Bool) {
  let mut start = 0
  while start < text.length() &&
        text[start] is (' ' | '\t' | '\n' | '\r' | '\u000b' | '\u000c') {
    start += 1
  }
  let (negative, start) = scan_sign(text, start)
  if word_at(text, start, "inf") {
    let end = if word_at(text, start + 3, "inity") {
      start + 8
    } else {
      start + 3
    }
    return (Infinity(negative), end, false)
  }
  if word_at(text, start, "nan") {
    let mut end = start + 3
    if end < text.length() && text[end] == '(' {
      let mut next = end + 1
      while next < text.length() &&
            text[next] is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_') {
        next += 1
      }
      if next < text.length() && text[next] == ')' {
        end = next + 1
      }
    }
    return (NaN(negative), end, false)
  }
  let hex = text[start:] is ['0', 'x' | 'X', ..]
  let first = if hex { start + 2 } else { start }
  let point = digits_end(text, first, hex)
  let fraction = if point < text.length() && text[point] == '.' {
    point + 1
  } else {
    point
  }
  let last = digits_end(text, fraction, hex)
  if point == first && fraction == last {
    return if hex {
      (zero(negative~), start + 1, false)
    } else {
      (zero(), 0, false)
    }
  }
  let (power, end) = scan_exponent(text, last, hex)
  let digits = if fraction == last {
    text[first:point]
  } else if first == point {
    text[fraction:last]
  } else {
    let joined = StringBuilder()
    joined.write_view(text[first:point])
    joined.write_view(text[fraction:last])
    joined.to_string()[:]
  }
  let digits = digits.trim_start(chars="0")
  if digits.is_empty() {
    return (zero(negative~), end, false)
  }
  let significant = digits.trim_end(chars="0")
  let trailing = digits.length() - significant.length()
  let places = last - fraction
  let scale = power +
    (trailing - places).to_int64() * (if hex { 4L } else { 1L })
  // All profiles, including binary128, fit inside these decimal bounds.
  if !hex {
    let magnitude = significant.length().to_int64() + scale
    if magnitude > 6000L {
      return (Infinity(negative), end, true)
    }
    if magnitude < -6000L {
      return (zero(negative~), end, true)
    }
  }
  let coefficient = try! @string.parse_bigint(
    significant,
    radix=if hex { 16 } else { 10 },
  )
  let (value, range_error) = if hex || scale == 0L {
    round_ratio(negative, coefficient, 1, scale, profile)
  } else {
    let factor = BigInt::from_int(5).pow(BigInt::from_int(scale.abs().to_int()))
    if scale > 0L {
      round_ratio(negative, coefficient * factor, 1, scale, profile)
    } else {
      round_ratio(negative, coefficient, factor, scale, profile)
    }
  }
  (value, end, range_error)
}
