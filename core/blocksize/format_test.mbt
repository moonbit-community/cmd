///|
test "apparent block counts round without signed addition overflow" {
  assert_eq(@blocksize.Fixed(1024UL).format(0UL, inodes=false), "0")
  assert_eq(@blocksize.Fixed(1024UL).format(1UL, inodes=false), "1")
  assert_eq(@blocksize.Fixed(1024UL).format(1024UL, inodes=false), "1")
  assert_eq(
    @blocksize.Fixed(2UL).format(9223372036854775807UL, inodes=false),
    "4611686018427387904",
  )
  assert_eq(
    @blocksize.Fixed(2UL).format(18446744073709551615UL, inodes=false),
    "9223372036854775808",
  )
  assert_eq(
    @blocksize.Human.format(18446744073709551615UL, inodes=false),
    "16E",
  )
  assert_eq(@blocksize.Si.format(18446744073709551615UL, inodes=false), "19E")
}

///|
test "human units change at the rounded boundary and labels respect inode counts" {
  assert_eq(@blocksize.Human.format(1024UL * 1023UL, inodes=false), "1023K")
  assert_eq(
    @blocksize.Human.format(1024UL * 1023UL + 1UL, inodes=false),
    "1.0M",
  )
  assert_eq(@blocksize.Si.format(9901UL, inodes=false), "10k")
  let unit = @blocksize.parse("'KiB", option="-B")
  assert_eq(unit.format(1025UL, inodes=false), "2KiB")
  assert_eq(unit.format(1025UL, inodes=true), "1025B")
}

///|
test "unsigned blocks and signed thresholds have distinct limits" {
  assert_true(
    @blocksize.parse("0xffffffffffffffff", option="-B")
    is Fixed(18446744073709551615UL),
  )
  assert_eq(@blocksize.threshold("-8E", option="-t"), -9223372036854775808L)
  assert_eq(@blocksize.threshold("0b101", option="-t"), 5L)
  assert_eq(@blocksize.threshold("017", option="-t"), 15L)
  assert_eq(@blocksize.threshold("0Q", option="-t"), 0L)
  for
    (raw, expected) in [
      ("-0K", "invalid --threshold argument '-0'"),
      ("8E", "-t argument '8E' too large"),
      ("+K", "invalid -t argument '+K'"),
      (
        "9223372036854775808x", "invalid suffix in -t argument '9223372036854775808x'",
      ),
    ] {
    try @blocksize.threshold(raw, option="-t") catch {
      Failure(msg) => assert_eq(msg, expected)
    } noraise {
      _ => fail("accepted " + raw)
    }
  }
  try @blocksize.parse("0x", option="-B") catch {
    Failure(msg) => assert_eq(msg, "invalid -B argument '0x'")
  } noraise {
    _ => fail("accepted zero blocks")
  }
}
