///|
fn hexadecimal(
  coefficient : BigInt,
  exponent : Int32,
  precision : Int32?,
  alternate : Bool,
  upper : Bool,
  profile : Profile,
  normalized : Bool,
) -> String {
  let (bits, minimum, _) = limits(profile)
  let leading_bits = if profile is Extended80 && !normalized { 4 } else { 1 }
  let fraction_digits = (bits - leading_bits + 3) / 4
  let mut displayed_exponent = if coefficient.is_zero() {
    0
  } else {
    Int32::max(coefficient.bit_length() - 1 + exponent, minimum) -
    leading_bits +
    1
  }
  let shift = exponent - displayed_exponent + 4 * fraction_digits
  let significand = if coefficient.is_zero() {
    coefficient
  } else if shift >= 0 {
    coefficient << shift
  } else {
    coefficient >> -shift
  }
  let requested = precision.unwrap_or(fraction_digits)
  let places = Int32::min(requested, fraction_digits)
  let rounded = if places < fraction_digits {
    rounded_quotient(
      significand,
      BigInt::from_int(1) << (4 * (fraction_digits - places)),
    ).0
  } else {
    significand
  }
  let rounded = if leading_bits == 4 && rounded.bit_length() > 4 * places + 4 {
    displayed_exponent += 1
    rounded >> 1
  } else {
    rounded
  }
  let text = rounded.to_string(radix=16)
  let out = StringBuilder()
  out.write_string("0x")
  let split = text.length() - places
  if split <= 0 {
    out.write_char('0')
  } else {
    out.write_view(text[:split])
  }
  let tail = text[Int32::max(0, split):]
  let fraction = if precision is None { tail.trim_end(chars="0") } else { tail }
  if !fraction.is_empty() || alternate || (precision is Some(n) && n > 0) {
    out.write_char('.')
    if !fraction.is_empty() {
      for _ in 0..<-split {
        out.write_char('0')
      }
      out.write_view(fraction)
    }
    if requested > places {
      out.write_string("0".repeat(requested - places))
    }
  }
  out.write_char('p')
  if displayed_exponent >= 0 {
    out.write_char('+')
  }
  out.write_string(displayed_exponent.to_string())
  let magnitude = out.to_string()
  if upper {
    magnitude.to_upper()
  } else {
    magnitude
  }
}

///|
/// Match GNU ftoastr's general-format precision search, including its normal
/// minimum precision and shorter subnormal search.
pub fn format_roundtrip(value : Value, profile : Profile) -> String {
  let sign = if value.is_negative() { "-" } else { "" }
  guard value is Finite(_, coefficient, exponent) else {
    return sign + format_magnitude(value, 'g', None, false, profile)
  }
  if coefficient.is_zero() {
    return sign + "0"
  }
  let trailing = coefficient.ctz()
  let coefficient = coefficient >> trailing
  let exponent = exponent + trailing
  let decimal = Decimal::from_binary(coefficient, exponent)
  let (bits, minimum, _) = limits(profile)
  let start = if coefficient.bit_length() - 1 + exponent < minimum {
    1
  } else {
    (bits - 1) * 30103 / 100000
  }
  let bound = (bits * 146 + 484) / 485 + 1
  for precision = start; ; precision = precision + 1 {
    let text = decimal.format('g', precision, false)
    if precision >= bound ||
      (
        parse_prefix(text, profile).0 is Finite(_, c, e) &&
        c == coefficient &&
        e == exponent
      ) {
      return sign + text
    }
  }
}

///|
pub fn format_magnitude(
  value : Value,
  conversion : Char,
  precision : Int32?,
  alternate : Bool,
  profile : Profile,
  normalized_hex~ : Bool = true,
) -> String {
  let upper = conversion is ('A' | 'E' | 'F' | 'G')
  match value {
    NaN(_) => if upper { "NAN" } else { "nan" }
    Infinity(_) => if upper { "INF" } else { "inf" }
    Finite(_, coefficient, exponent) =>
      if conversion is ('a' | 'A') {
        hexadecimal(
          coefficient, exponent, precision, alternate, upper, profile, normalized_hex,
        )
      } else {
        Decimal::from_binary(coefficient, exponent).format(
          conversion,
          precision.unwrap_or(6),
          alternate,
        )
      }
  }
}
