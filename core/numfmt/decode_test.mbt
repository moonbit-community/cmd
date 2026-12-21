///|
test "binary decode preserves negative NaN for C formatting" {
  for
    (data, profile) in [
      (b"\x00\x00\xc0\xff", @numfmt.Binary32),
      (b"\x00\x00\x00\x00\x00\x00\xf8\xff", @numfmt.Binary64),
      (
        b"\x00\x00\x00\x00\x00\x00\x00\xc0\xff\xff\x00\x00\x00\x00\x00\x00",
        @numfmt.Extended80,
      ),
    ] {
    let value = @numfmt.decode(data[:], profile)
    assert_true(value is NaN(true))
    assert_eq(@numfmt.format_roundtrip(value, profile), "-nan")
  }
}

///|
test "decode pads short physical slots and ignores bytes beyond the slot" {
  for
    (bytes, big_endian, expected) in [
      (b"\x3c", true, "1"),
      (b"\x01", false, "6e-08"),
      (b"\x00\x80\xff", false, "-0"),
    ] {
    let value = @numfmt.decode(bytes, @numfmt.Binary16, big_endian~)
    assert_eq(@numfmt.format_roundtrip(value, @numfmt.Binary16), expected)
  }
}
