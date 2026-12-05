///|
#derive(Eq, ToJson, Debug)
pub(all) enum UnaryMath {
  Absolute
  Trunc
  NearestEven
  Exp2
  Exp10
  Expm1
  Log1p
  Log2
  Log10
  Cbrt
  Sinh
  Cosh
  Tanh
  Asinh
  Acosh
  Atanh
  Frexp
  Modf
  Significand
  Logb
}

///|
#derive(Eq, ToJson, Debug)
pub(all) enum BinaryMath {
  Power
  Atan2
  Hypot
  Minimum
  Maximum
  Fmod
  PositiveDifference
  CopySign
  Scale
}

///|
fn math_number(value : Json) -> Double raise InterpreterError {
  match value {
    Number(n, ..) => n
    _ => raise TypeError(describe_value(value) + " number required")
  }
}

///|
fn with_sign(value : Double, sign : Double) -> Double {
  let magnitude = value.reinterpret_as_uint64() & 0x7fffffffffffffffUL
  let sign_bit = sign.reinterpret_as_uint64() & 0x8000000000000000UL
  (magnitude | sign_bit).reinterpret_as_double()
}

///|
fn nearest_even(n : Double) -> Double {
  if !n.is_finite() || n == n.trunc() {
    return n
  }
  let lower = n.floor()
  let part = n - lower
  let result = if part < 0.5 || (part == 0.5 && lower % 2.0 == 0.0) {
    lower
  } else {
    lower + 1.0
  }
  with_sign(result, n)
}

///|
fn fraction_exponent(n : Double) -> (Double, Int32) {
  if n == 0 || !n.is_finite() {
    return (n, 0)
  }
  let bits = n.reinterpret_as_uint64()
  let exponent = ((bits >> 52) & 0x7ffUL).to_int()
  if exponent == 0 {
    // Normalizing a subnormal recovers its leading fraction bit.
    let (fraction, shifted) = fraction_exponent(n * 18014398509481984.0)
    return (fraction, shifted - 54)
  }
  let fraction = (bits & 0x800fffffffffffffUL) | (1022UL << 52)
  (fraction.reinterpret_as_double(), exponent - 1022)
}

///|
fn UnaryMath::apply(self : UnaryMath, n : Double) -> Json {
  let result = match self {
    Absolute => n.abs()
    Trunc => n.trunc()
    NearestEven => nearest_even(n)
    Exp2 => @math.pow(2.0, n)
    Exp10 => @math.pow(10.0, n)
    Expm1 => @math.expm1(n)
    Log1p => @math.ln_1p(n)
    Log2 => @math.log2(n)
    Log10 => @math.log10(n)
    Cbrt => @math.cbrt(n)
    Sinh => @math.sinh(n)
    Cosh => @math.cosh(n)
    Tanh => @math.tanh(n)
    Asinh => @math.asinh(n)
    Acosh => @math.acosh(n)
    Atanh => @math.atanh(n)
    Frexp => {
      let (fraction, exponent) = fraction_exponent(n)
      return Json::array([
        Json::number(fraction),
        Json::number(exponent.to_double()),
      ])
    }
    Modf => {
      let whole = n.trunc()
      let part = if n.is_inf() { 0.0 } else { n - whole }
      return Json::array([Json::number(with_sign(part, n)), Json::number(whole)])
    }
    Significand => {
      let (fraction, _) = fraction_exponent(n)
      fraction * 2.0
    }
    Logb =>
      if n == 0 {
        @double.neg_infinity
      } else if !n.is_finite() {
        n.abs()
      } else {
        let (_, exponent) = fraction_exponent(n)
        (exponent - 1).to_double()
      }
  }
  Json::number(result)
}

///|
fn BinaryMath::apply(self : BinaryMath, a : Double, b : Double) -> Double {
  match self {
    Power => @math.pow(a, b)
    Atan2 => @math.atan2(a, b)
    Hypot => @math.hypot(a, b)
    Minimum => if b.is_nan() || a < b { a } else { b }
    Maximum => if b.is_nan() || a > b { a } else { b }
    Fmod => a % b
    PositiveDifference => if a <= b { 0.0 } else { a - b }
    CopySign => with_sign(a, b)
    // Any finite double overflows or underflows outside these scaling bounds.
    Scale => @math.scalbn(a, b.clamp(min=-2200.0, max=2200.0).to_int())
  }
}
