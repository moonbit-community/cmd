///|
/// Decode a frozen-profile element. Short elements are padded with physical
/// trailing zeros; Extended80 uses the selected 16-byte x87 storage slot.
pub fn decode(
  data : BytesView,
  profile : Profile,
  big_endian~ : Bool = false,
) -> Value {
  let (precision, exponent_bits) = profile.layout()
  let explicit_bit = profile is Extended80
  let size = if explicit_bit { 16 } else { (precision + exponent_bits) / 8 }
  let bits = if big_endian && data.length() >= size {
    BigInt::from_octets(data[:size])
  } else {
    let bytes = Bytes::makei(size, index => {
      let source = if big_endian { index } else { size - index - 1 }
      if source < data.length() {
        data[source]
      } else {
        b'\x00'
      }
    })
    BigInt::from_octets(bytes[:])
  }
  let fraction_bits = precision - 1
  let stored_significand = if explicit_bit { precision } else { fraction_bits }
  let header = (bits >> stored_significand).to_int()
  let exponent_mask = (1 << exponent_bits) - 1
  let exponent = header & exponent_mask
  let negative = (header & (1 << exponent_bits)) != 0
  let leading_bit = BigInt::from_int(1) << fraction_bits
  let fraction = bits & (leading_bit - 1)
  let integer_bit = if explicit_bit {
    !(bits & leading_bit).is_zero()
  } else {
    exponent != 0
  }
  if exponent == exponent_mask {
    return if fraction.is_zero() && integer_bit {
      Infinity(negative)
    } else {
      NaN(negative)
    }
  }
  if explicit_bit && exponent != 0 && !integer_bit {
    return NaN(negative)
  }
  let coefficient = if integer_bit { fraction | leading_bit } else { fraction }
  let bias = exponent_mask >> 1
  finite(negative, coefficient, Int32::max(1, exponent) - bias - fraction_bits)
}
