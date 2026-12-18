///|
pub(all) enum Profile {
  Binary16
  BFloat16
  Binary32
  Binary64
  Extended80
  Binary128
}

///|
/// A finite value stores its sign, nonnegative coefficient and power of two.
pub(all) enum Value {
  Finite(Bool, BigInt, Int32)
  Infinity(Bool)
  NaN(Bool)
}

///|
// Precision includes the leading bit, even when it is implicit on disk.
fn Profile::layout(self : Profile) -> (Int32, Int32) {
  match self {
    Binary16 => (11, 5)
    BFloat16 => (8, 8)
    Binary32 => (24, 8)
    Binary64 => (53, 11)
    Extended80 => (64, 15)
    Binary128 => (113, 15)
  }
}

///|
fn limits(profile : Profile) -> (Int32, Int32, Int32) {
  let (precision, exponent_bits) = profile.layout()
  let bias = (1 << (exponent_bits - 1)) - 1
  (precision, 1 - bias, bias)
}

///|
pub fn zero(negative~ : Bool = false) -> Value {
  Finite(negative, 0, 0)
}

///|
pub fn Value::is_negative(self : Value) -> Bool {
  match self {
    Finite(sign, _, _) | Infinity(sign) | NaN(sign) => sign
  }
}

///|
fn finite(negative : Bool, coefficient : BigInt, exponent : Int32) -> Value {
  if coefficient.is_zero() {
    return zero(negative~)
  }
  let trailing = coefficient.ctz()
  Finite(negative, coefficient >> trailing, exponent + trailing)
}

///|
fn rounded_quotient(numerator : BigInt, denominator : BigInt) -> (BigInt, Bool) {
  let quotient = numerator / denominator
  let remainder = numerator - quotient * denominator
  let order = (remainder << 1).compare(denominator)
  let up = order > 0 || (order == 0 && (quotient.to_int() & 1) != 0)
  (if up { quotient + 1 } else { quotient }, !remainder.is_zero())
}

///|
/// Round (numerator / denominator) * 2^scale. Keep the scale separate until
/// the leading bit is in range so extreme exponents never cause large shifts.
fn round_ratio(
  negative : Bool,
  numerator : BigInt,
  denominator : BigInt,
  scale : Int64,
  profile : Profile,
) -> (Value, Bool) {
  if numerator.is_zero() {
    return (zero(negative~), false)
  }
  let (precision, minimum, maximum) = limits(profile)
  let bits = numerator.bit_length() - denominator.bit_length()
  let lower = if denominator == 1 {
    false
  } else if bits >= 0 {
    numerator < denominator << bits
  } else {
    numerator << -bits < denominator
  }
  let leading = scale + bits.to_int64() - (if lower { 1L } else { 0L })
  if leading > maximum.to_int64() {
    return (Infinity(negative), true)
  }
  if leading < (minimum - precision).to_int64() {
    return (zero(negative~), true)
  }
  let exponent = Int32::max(leading.to_int(), minimum) - precision + 1
  let shift = (scale - exponent.to_int64()).to_int()
  if denominator == 1 && shift >= 0 {
    return (finite(negative, numerator, scale.to_int()), false)
  }
  let (rounded, inexact) = if shift >= 0 {
    rounded_quotient(numerator << shift, denominator)
  } else {
    rounded_quotient(numerator, denominator << -shift)
  }
  if rounded.bit_length() - 1 + exponent > maximum {
    return (Infinity(negative), true)
  }
  (finite(negative, rounded, exponent), leading.to_int() < minimum && inexact)
}

///|
/// Round to the nearest value in the given binary profile, breaking ties
/// toward an even significand. Preserve signed zero, infinities and NaNs.
pub fn Value::round(self : Value, profile : Profile) -> Value {
  match self {
    Finite(negative, coefficient, exponent) =>
      round_ratio(negative, coefficient, 1, exponent.to_int64(), profile).0
    Infinity(_) | NaN(_) => self
  }
}
