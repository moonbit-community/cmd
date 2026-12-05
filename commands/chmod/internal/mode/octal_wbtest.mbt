///|
test "octal permission modes accept octal digits and enforce the upper bound" {
  for
    (text, mode) in [
      ("0", 0),
      ("0755", 0o755),
      ("0640", 0o640),
      ("7777", 0o7777),
      ("000000000000007", 7),
    ] {
    assert_eq(parse_octal_mode(text), mode)
  }
  for
    (text, message) in [
      ("", "empty mode"),
      ("0o", "invalid mode"),
      ("0o644", "invalid mode"),
      ("8", "invalid mode"),
      (" 7", "invalid mode"),
      ("u=rwx", "invalid mode"),
      ("10000", "mode out of range"),
      ("777777777777777777777", "mode out of range"),
    ] {
    try parse_octal_mode(text) catch {
      Failure(actual) => assert_true(actual.has_suffix("FAILED: " + message))
      _ => fail("unexpected mode error")
    } noraise {
      _ => fail("invalid mode accepted: " + text)
    }
  }
}
