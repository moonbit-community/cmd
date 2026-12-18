///|
test "creation starts from zero and distinguishes files from directories" {
  for
    (text, file, directory) in [
      ("0751", 0o751, 0o751),
      ("0000000", 0, 0),
      ("u+x", 0o100, 0o100),
      ("a+X", 0, 0o111),
      ("u=x,g+X", 0o110, 0o110),
      ("=rw,u+x,g=u,o=rx", 0o775, 0o775),
      ("a+s,a=u", 0, 0o6000),
      ("+755,-022,o-r", 0o751, 0o751),
    ] {
    assert_eq(@filemode.creation(text, directory=false).bits, file, msg=text)
    assert_eq(
      @filemode.creation(text, directory=true).bits,
      directory,
      msg=text,
    )
  }
  assert_eq(@filemode.creation("u+x", directory=true).affected, 0o100)
  assert_eq(@filemode.creation("=755", directory=true).affected, 0o7777)
  assert_eq(@filemode.creation("0755", directory=true).affected, 0o1777)
  assert_eq(
    @filemode.creation("g=u,o-r", directory=false, initial=0o644).bits,
    0o660,
  )
  assert_eq(
    @filemode.creation("0750", directory=true, initial=0o2777).bits,
    0o2750,
  )
  for text in ["", "197", "10000", "u+7", "a+rx,", "g=uw", "0o700", "+755-x"] {
    try @filemode.creation(text, directory=false) catch {
      @filemode.Invalid => ()
      error => raise error
    } noraise {
      _ => fail("invalid mode accepted: " + text)
    }
  }
}

///|
test "parse distinguishes numeric modes from closed symbolic expressions" {
  for
    (text, bits) in [
      ("0", 0),
      ("0755", 0o755),
      ("0640", 0o640),
      ("7777", 0o7777),
      ("000000000000007", 7),
    ] {
    guard @filemode.parse(text) is Numeric(value) else { fail(text) }
    assert_eq(value, bits)
  }
  for
    (text, bits) in [
      ("a=rw,u+x", 0o766),
      ("u=rw,g=u,o=", 0o660),
      ("a=x,g+X,o-x,u+s,g+s,o+t", 0o7110),
      ("a=rw+X", 0o666),
      ("a=rwx,g-u", 0o707),
      ("a-rwxst", 0),
      ("a=rwx", 0o777),
      ("u=rw,g=r,o=", 0o640),
      ("u=r,g=rw,o=x", 0o461),
      ("a-s,a-u,g=,o=", 0),
    ] {
    guard @filemode.parse(text) is Symbolic(value) else { fail(text) }
    assert_eq(value, bits)
  }
}

///|
test "parse reports syntax before omitted classes and dependence on old bits" {
  for
    text in [
      "0o", "0o644", "8", " 7", "777777777777777777777", "+r,u+7", "u+r,", "u+🌙",
    ] {
    try @filemode.parse(text) catch {
      @filemode.Invalid => ()
      error => raise error
    } noraise {
      _ => fail(text)
    }
  }
  try @filemode.parse("u+x,+r") catch {
    @filemode.OmittedClasses => ()
    error => raise error
  } noraise {
    _ => fail("accepted omitted classes")
  }
  // Both all-zero and all-one inputs yield zero for the last expression.
  for text in ["u+x", "u=rw", "a-s,o=,u-g,g="] {
    try @filemode.parse(text) catch {
      @filemode.ExistingBits => ()
      error => raise error
    } noraise {
      _ => fail(text)
    }
  }
}
