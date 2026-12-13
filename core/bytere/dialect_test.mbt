///|
test "GNU dialects select literal and operator spellings independently" {
  let syntaxes : Array[(@bytere.RegexDialect, String, String)] = [
    (Emacs, "a+", "a\\+"),
    (FindutilsDefault, "a+", "a\\+"),
    (Grep, "a\\+", "a+"),
    (PosixBasic, "a\\+", "a+"),
    (PosixMinimalBasic, "aa*", "a\\+"),
    (PosixExtended, "a+", "a\\+"),
    (Awk, "a+", "a\\+"),
    (PosixAwk, "a+", "a\\+"),
    (GnuAwk, "a+", "a\\+"),
    (Egrep, "a+", "a\\+"),
  ]
  for (dialect, repeated, literal) in syntaxes {
    let plus = @bytere.WholeRegex::compile(repeated, dialect, CBytes)
    assert_true(plus.matches("aaa"))
    assert_false(plus.matches("zaaa"))
    assert_true(
      @bytere.WholeRegex::compile(literal, dialect, CBytes).matches("a+"),
    )
  }
}

///|
test "findutils explicit default and Emacs handle embedded newlines differently" {
  for profile in [@textwidth.CBytes, Utf8] {
    assert_false(
      @bytere.WholeRegex::compile("a.b", Emacs, profile).matches("a\nb"),
    )
    assert_true(
      @bytere.WholeRegex::compile("a.b", FindutilsDefault, profile).matches(
        "a\nb",
      ),
    )
    assert_true(
      @bytere.WholeRegex::compile("a$\n^b", PosixExtended, profile).matches(
        "a\nb",
      ),
    )
    assert_true(@bytere.WholeRegex::compile("a\nb", Grep, profile).matches("b"))
    assert_false(
      @bytere.WholeRegex::compile("a\nb", Emacs, profile).matches("b"),
    )
    assert_false(
      @bytere.WholeRegex::compile(".", PosixBasic, profile).matches("\u0000"),
    )
    assert_true(
      @bytere.WholeRegex::compile(".", Grep, profile).matches("\u0000"),
    )
  }
}

///|
test "GNU case insensitive backreferences compare complete characters in UTF-8" {
  let echo = @bytere.WholeRegex::compile(
    "(.)\\1",
    PosixExtended,
    Utf8,
    ignore_case=true,
  )
  assert_true(echo.matches("Σς"))
  assert_true(echo.matches("éÉ"))
  assert_false(echo.matches("Σx"))
  assert_false(
    @bytere.WholeRegex::compile(
      "(.)\\1",
      PosixExtended,
      CBytes,
      ignore_case=true,
    ).matches("éÉ"),
  )
}

///|
test "GNU repetition errors retain their dialect and branch scope" {
  for
    (dialect, pattern) in [
      (@bytere.RegexDialect::PosixBasic, "x**"),
      (PosixExtended, "{2}a"),
      (PosixExtended, "(a)|\\1"),
      (GnuAwk, "a{}"),
      (Egrep, "(^*)"),
      (Emacs, "\\(\\1\\)"),
    ] {
    let rejected = try {
      ignore(@bytere.WholeRegex::compile(pattern, dialect, CBytes))
      false
    } catch {
      @bytere.PatternError(_) => true
    }
    assert_true(rejected, msg=pattern)
  }
  assert_true(@bytere.WholeRegex::compile("a**", Grep, CBytes).matches(""))
  assert_true(
    @bytere.WholeRegex::compile("a{bad}", GnuAwk, CBytes).matches("a{bad}"),
  )
  assert_true(
    @bytere.WholeRegex::compile("[[.a.]]", Emacs, CBytes).matches("a"),
  )
}
