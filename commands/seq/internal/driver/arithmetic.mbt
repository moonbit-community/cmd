///|
fn compare_binary(left : @numfmt.Value, right : @numfmt.Value) -> Int32 {
  match (left, right) {
    (NaN(_), _) | (_, NaN(_)) => 0
    (Infinity(a), Infinity(b)) => if a == b { 0 } else if a { -1 } else { 1 }
    (Infinity(negative), _) => if negative { -1 } else { 1 }
    (_, Infinity(negative)) => if negative { 1 } else { -1 }
    (
      Finite(sign1, coefficient1, exponent1),
      Finite(sign2, coefficient2, exponent2),
    ) => {
      if coefficient1.is_zero() && coefficient2.is_zero() {
        return 0
      }
      if sign1 != sign2 {
        return if sign1 { -1 } else { 1 }
      }
      let exponent = Int32::min(exponent1, exponent2)
      let order = (coefficient1 << (exponent1 - exponent)).compare(
        coefficient2 << (exponent2 - exponent),
      )
      if sign1 {
        -order
      } else {
        order
      }
    }
  }
}

///|
fn sequence_value(
  first : @numfmt.Value,
  step : @numfmt.Value,
  index : BigInt,
  profile : @numfmt.Profile,
) -> @numfmt.Value {
  // The index, multiplication and addition each round at the host precision.
  let index = @numfmt.Finite(false, index, 0).round(profile)
  match (first, step, index) {
    (
      Finite(sign1, coefficient1, exponent1),
      Finite(sign2, coefficient2, exponent2),
      Finite(_, count, count_exponent),
    ) => {
      let product = @numfmt.Finite(
        sign2,
        coefficient2 * count,
        exponent2 + count_exponent,
      ).round(profile)
      guard product
        is Finite(product_sign, product_coefficient, product_exponent) else {
        return product
      }
      let exponent = Int32::min(exponent1, product_exponent)
      let left = coefficient1 << (exponent1 - exponent)
      let right = product_coefficient << (product_exponent - exponent)
      let sum = (if sign1 { -left } else { left }) +
        (if product_sign { -right } else { right })
      let negative = sum.compare_int(0) < 0 ||
        (sum.is_zero() && sign1 && product_sign)
      @numfmt.Finite(negative, if negative { -sum } else { sum }, exponent).round(
        profile,
      )
    }
    (Infinity(sign), _, _) => Infinity(sign)
    (_, Infinity(sign), _) => Infinity(sign)
    _ => NaN(false)
  }
}
