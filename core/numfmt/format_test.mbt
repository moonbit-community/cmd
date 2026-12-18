///|
test "numeric prefix parsing keeps explicit radices and signed zero" {
  for
    (text, expected, consumed) in [
      ("0008rest", "8", 4),
      ("0x00f.rest", "15", 6),
      ("0x", "0", 1),
      ("1e+🌓", "1", 1),
      ("0x1.fp-", "1.9375", 5),
      ("-InFiNiTy!", "inf", 9),
      ("NaN(a_b)", "nan", 8),
      ("NaN(a-b)", "nan", 3),
      ("000.125e2rest", "12.5", 9),
    ] {
    let (value, length, range_error) = @numfmt.parse_prefix(
      text,
      @numfmt.Binary64,
    )
    assert_eq(length, consumed)
    assert_false(range_error)
    assert_eq(
      @numfmt.format_magnitude(value, 'g', None, false, @numfmt.Binary64),
      expected,
    )
  }
  let (value, consumed, range_error) = @numfmt.parse_prefix(
    "-000.0rest",
    @numfmt.Binary64,
  )
  assert_true(value.is_negative())
  assert_eq(consumed, 6)
  assert_false(range_error)
}

///|
test "binary profiles round hexadecimal midpoint inputs to even" {
  for
    (profile, midpoint, above, expected) in [
      (
        @numfmt.Binary64,
        "0x1.00000000000008p0",
        "0x1.00000000000018p0",
        "0x1.0000000000002p+0",
      ),
      (
        @numfmt.Extended80,
        "0x1.0000000000000001p0",
        "0x1.0000000000000003p0",
        "0x1.0000000000000004p+0",
      ),
      (
        @numfmt.Binary128,
        "0x1." + "0".repeat(28) + "8p0",
        "0x1." + "0".repeat(27) + "18p0",
        "0x1." + "0".repeat(27) + "2p+0",
      ),
    ] {
    assert_eq(
      @numfmt.format_roundtrip(
        @numfmt.parse_prefix(midpoint, profile).0,
        profile,
      ),
      "1",
    )
    assert_eq(
      @numfmt.format_magnitude(
        @numfmt.parse_prefix(above, profile).0,
        'a',
        None,
        false,
        profile,
      ),
      expected,
    )
  }
}

///|
test "binary64 format preserves hex ties subnormal zero and decimal precision" {
  for
    (text, conversion, precision, alternate, expected) in [
      ("0.5", 'f', Some(0), false, "0"),
      ("2.5", 'e', Some(0), true, "2.e+00"),
      ("3.5", 'E', Some(0), false, "4E+00"),
      ("9.999", 'g', Some(1), false, "1e+01"),
      ("0.00009999", 'G', Some(2), true, "0.00010"),
      ("0", 'G', Some(3), true, "0.00"),
      ("1.03125", 'a', Some(1), false, "0x1.0p+0"),
      ("1.09375", 'a', Some(1), false, "0x1.2p+0"),
      ("1.5", 'a', Some(0), true, "0x2.p+0"),
      ("0x1p-1074", 'a', None, false, "0x0.0000000000001p-1022"),
      ("0.1", 'f', Some(30), false, "0.100000000000000005551115123126"),
      ("0.1", 'a', Some(20), false, "0x1.999999999999a0000000p-4"),
    ] {
    assert_eq(
      @numfmt.format_magnitude(
        @numfmt.parse_prefix(text, @numfmt.Binary64).0,
        conversion,
        precision,
        alternate,
        @numfmt.Binary64,
      ),
      expected,
    )
  }
}

///|
test "numeric prefixes distinguish malformed overflow and exact subnormal" {
  assert_eq(@numfmt.parse_prefix("bad", @numfmt.Binary64).1, 0)
  for
    (text, expected, error) in [
      ("1e999999999999999999999", "inf", true),
      ("-1e-999999999999999999999", "-0", true),
      ("0x1p-1074", "5e-324", false),
      ("0x1p-1075", "0", true),
    ] {
    let (value, consumed, range_error) = @numfmt.parse_prefix(
      text,
      @numfmt.Binary64,
    )
    assert_eq((consumed, range_error), (text.length(), error))
    assert_eq(@numfmt.format_roundtrip(value, @numfmt.Binary64), expected)
  }
}

///|
test "a large exponent can cancel the fractional position exactly" {
  let text = "0x." + "0".repeat(250000) + "1p1000004"
  let (value, consumed, range_error) = @numfmt.parse_prefix(
    text,
    @numfmt.Binary64,
  )
  assert_eq(consumed, text.length())
  assert_false(range_error)
  assert_eq(@numfmt.format_roundtrip(value, @numfmt.Binary64), "1")
}

///|
test "profile rounding handles halfway values, carry and extreme binary scales" {
  for
    (value, expected) in [
      (@numfmt.Finite(false, 2049, 0), "2048"),
      (@numfmt.Finite(false, 2051, 0), "2052"),
      (@numfmt.Finite(true, 1, -25), "-0"),
      (@numfmt.Finite(true, 65520, 0), "-inf"),
      (@numfmt.Finite(false, 1, 2147483647), "inf"),
      (@numfmt.Finite(false, 1, -2147483648), "0"),
      (@numfmt.NaN(true), "-nan"),
    ] {
    let rounded = value.round(@numfmt.Binary16)
    assert_eq(@numfmt.format_roundtrip(rounded, @numfmt.Binary16), expected)
  }
}
