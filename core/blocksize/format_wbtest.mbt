///|
test "apparent block counts round without signed addition overflow" {
  assert_eq(blocks(0UL, 1024UL), 0UL)
  assert_eq(blocks(1UL, 1024UL), 1UL)
  assert_eq(blocks(1024UL, 1024UL), 1UL)
  assert_eq(blocks(9223372036854775807UL, 2UL), 4611686018427387904UL)
  assert_eq(blocks(18446744073709551615UL, 2UL), 9223372036854775808UL)
  assert_eq(UnitSize::Human.format(18446744073709551615UL, inodes=false), "16E")
  assert_eq(UnitSize::Si.format(18446744073709551615UL, inodes=false), "19E")
}
