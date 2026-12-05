///|
test "POSIX option processing stops at the first user operand" {
  guard arguments(["-a", "person", "-Z"], posix=true) is Report(flags, operands) else {
    fail("expected a report request")
  }
  assert_true(flags.contains("compatibility"))
  assert_eq(operands, ["person", "-Z"])
  guard arguments(["--", "--context", "-g"], posix=false)
    is Report(flags, operands) else {
    fail("expected literal operands")
  }
  assert_true(flags.is_empty())
  assert_eq(operands, ["--context", "-g"])
}

///|
test "help and version stop before context and invalid options" {
  assert_true(arguments(["person", "--he", "-Z"], posix=false) is Help)
  assert_true(arguments(["-a", "--vers", "-?"], posix=false) is Version)
}
