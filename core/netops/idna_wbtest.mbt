///|
test "IDNA lookup includes both range endpoints and returns the fallback in gaps" {
  let ranges : FixedArray[(Int32, Int32, String)] = [
    (2, 4, "left"),
    (6, 6, "middle"),
    (10, 13, "right"),
  ]
  for
    (code, expected) in [
      (1, "gap"),
      (2, "left"),
      (4, "left"),
      (5, "gap"),
      (6, "middle"),
      (7, "gap"),
      (10, "right"),
      (13, "right"),
      (14, "gap"),
    ] {
    assert_eq(idna_range(ranges, code, "gap"), expected)
  }
}

///|
test "pinned IDNA rules retain historical codepoint bidi and underscore behavior" {
  for
    (input, expected) in [
      ("\u19DA.faß.example", "xn--pkf.xn--fa-hia.example"),
      ("א1١.faß.example", "xn--1-zhc05b.xn--fa-hia.example"),
      ("a·b.faß.example", "xn--ab-0ea.xn--fa-hia.example"),
      ("_é.faß.example", "xn--_-bga.xn--fa-hia.example"),
      ("℀.faß.example", "a/c.xn--fa-hia.example"),
      ("foo＠bar.example", "foo@bar.example"),
    ] {
    assert_eq(idna_host(input), expected, msg=input)
  }
  try idna_host("a/bü.example") catch {
    InvalidName => ()
  } noraise {
    _ => fail("non-LDH basic text cannot round-trip inside Punycode")
  }
}

///|
test "DNS length limits allow one final root dot" {
  let prefix = ("a".repeat(63) + ".").repeat(3)
  let host = prefix + "b".repeat(61)
  for valid in [host, host + "."] {
    assert_eq(idna_host(valid), valid)
  }
  for invalid in [host + "b", host + "b.", "a".repeat(64)] {
    try idna_host(invalid) catch {
      InvalidName => ()
    } noraise {
      _ => fail("expected an oversized DNS name to fail")
    }
  }
}
