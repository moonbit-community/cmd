///|
test "yes keeps a complete line even when it exceeds the output block" {
  let word = "汉".repeat(3000)
  assert_eq(output_block([word]), @utf8.encode(word + "\n"))
}
