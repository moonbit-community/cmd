///|
test "interaction follows option order and leaves literal operands alone" {
  let specs = option_specs()
  let parsed = @args.parse(["-fI", "--interactive", "a", "--", "-i"], specs)
  assert_eq(parsed.operands, ["a", "-i"])
  assert_true(interaction(parsed) is Always)
  assert_true(interaction(@args.parse(["-fiI"], specs)) is Once)
  assert_true(
    interaction(@args.parse(["-If", "--interactive=n"], specs)) is Force,
  )
  assert_true(
    interaction(@args.parse(["-i", "--interactive=no"], specs)) is Default,
  )
  for value in ["a", "yes"] {
    assert_true(
      interaction(@args.parse(["--interactive=" + value], specs)) is Always,
    )
  }
}
