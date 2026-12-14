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
  for text in ["", "197", "10000", "u+7", "a+rx,", "g=uw", "0o700", "+755-x"] {
    try @filemode.creation(text, directory=false) catch {
      @filemode.Invalid => ()
      error => raise error
    } noraise {
      _ => fail("invalid mode accepted: " + text)
    }
  }
}
