///|
test "infers only the final X run and validates explicit suffixes" {
  let parsed = parse_template("prefixXXXX.tailXXX.end", None)
  assert_eq(
    (parsed.prefix, parsed.width, parsed.suffix),
    ("prefixXXXX.tail", 3, ".end"),
  )
  let value = parsed.fill()
  assert_true(value.has_prefix("prefixXXXX.tail") && value.has_suffix(".end"))
  let explicit = parse_template("name.XXX", Some(".log"))
  assert_eq(
    (explicit.prefix, explicit.width, explicit.suffix),
    ("name.", 3, ".log"),
  )
  try parse_template("no-suffix", None) catch {
    MktempError(message) => assert_true(message.contains("too few X's"))
  } noraise {
    _ => fail("a template needs a run of X's")
  }
  for
    (template, suffix) in [
      ("name.XX.end", None),
      ("name.XXX.end", Some(".log")),
      ("name.XXX", Some("/bad")),
    ] {
    try parse_template(template, suffix) catch {
      MktempError(_) => ()
    } noraise {
      _ => fail("invalid templates must fail before creation")
    }
  }
}

///|
test "optional long tmpdir does not consume an operand or option value" {
  let specs = option_specs()
  let parsed = @args.parse(["--tmpdir", "name.XXX", "--", "--tmpdir"], specs)
  assert_eq(parsed.operands, ["name.XXX", "--tmpdir"])
  assert_true(parsed.contains("tmpdir"))
  assert_eq(parsed.last_value("tmpdir"), None)
  let values = @args.parse(["-dp", "--tmpdir", "--suffix", "--tmpdir"], specs)
  assert_eq(values.last_value("tmpdir"), Some("--tmpdir"))
  assert_eq(values.last_value("suffix"), Some("--tmpdir"))
}
