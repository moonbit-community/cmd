///|
/// Exact magnitude 0.digits * 10^point. Only zero has empty digits.
/// Other magnitudes have neither leading nor trailing zeros.
priv struct Decimal {
  digits : StringView
  point : Int32
}

///|
fn Decimal::from_binary(coefficient : BigInt, exponent : Int32) -> Decimal {
  if coefficient.is_zero() {
    return { digits: "", point: 0, }
  }
  let digits = if exponent >= 0 {
    (coefficient << exponent).to_string()
  } else {
    (coefficient * BigInt::from_int(5).pow(BigInt::from_int(-exponent))).to_string()
  }
  {
    digits: digits.trim_end(chars="0"),
    point: digits.length() + Int32::min(0, exponent),
  }
}

///|
fn Decimal::round(self : Decimal, keep : Int32) -> Decimal {
  let { digits, point, } = self
  if keep >= digits.length() {
    return self
  }
  if keep < 0 {
    return { digits: "", point: 0, }
  }
  // Without trailing zeros a dropped 5 is a tie only at the end.
  let up = match digits[keep] {
    '5' =>
      keep + 1 < digits.length() ||
      (keep > 0 && digits[keep - 1].to_int() % 2 == 1)
    digit => digit > '5'
  }
  if !up {
    return if keep == 0 {
      { digits: "", point: 0, }
    } else {
      { digits: digits[:keep].trim_end(chars="0"), point, }
    }
  }
  let prefix = digits[:keep].trim_end(chars="9")
  if prefix.is_empty() {
    return { digits: "1", point: point + 1, }
  }
  let last = prefix.length() - 1
  let rounded = StringBuilder()
  rounded.write_view(prefix[:last])
  rounded.write_char((prefix[last].to_int() + 1).unsafe_to_char())
  { digits: rounded.to_string()[:], point, }
}

///|
fn Decimal::format(
  self : Decimal,
  conversion : Char,
  precision : Int32,
  alternate : Bool,
) -> String {
  let keep = match conversion {
    'f' | 'F' => self.point + precision
    'e' | 'E' => precision + 1
    _ => Int32::max(precision, 1)
  }
  let rounded = self.round(keep)
  let digits = rounded.digits
  // %g chooses its notation after rounding, including carry into a new decade.
  let exponent = if digits.is_empty() { 0 } else { rounded.point - 1 }
  let scientific = match conversion {
    'f' | 'F' => false
    'e' | 'E' => true
    _ => exponent < -4 || exponent >= keep
  }
  let point = if scientific { 1 } else { exponent + 1 }
  let places = match conversion {
    'f' | 'F' | 'e' | 'E' => precision
    _ if alternate => keep - point
    _ => Int32::max(0, digits.length() - point)
  }
  let out = StringBuilder()
  // Always emit at least one digit before the decimal point.
  for i in Int32::min(0, point - 1)..<(point + places) {
    let digit = if i >= 0 && i < digits.length() {
      digits[i].to_int().unsafe_to_char()
    } else {
      '0'
    }
    out.write_char(digit)
    if i + 1 == point && (places > 0 || alternate) {
      out.write_char('.')
    }
  }
  if scientific {
    out.write_char(if conversion is ('E' | 'G') { 'E' } else { 'e' })
    out.write_char(if exponent < 0 { '-' } else { '+' })
    if exponent.abs() < 10 {
      out.write_char('0')
    }
    out.write_string(exponent.abs().to_string())
  }
  out.to_string()
}
