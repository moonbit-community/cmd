///|
test "directory headers quote operands and retain original option spelling" {
  assert_eq(
    command_prefix([
      "-rN", "--label", "old file", "--label=new", "left", "right",
    ]),
    "diff -rN --label 'old file' '--label=new'",
  )
  assert_eq(path_parts("left/name"), ("left", "name"))
}
