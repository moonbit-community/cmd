///|
test "shell quoting chooses delimiters from the entire word" {
  for
    (input, expected) in [
      ("", "''"),
      ("plain/name", "plain/name"),
      ("two words", "'two words'"),
      ("#a", "'#a'"),
      ("a#", "a#"),
      ("{", "'{'"),
      ("a{", "a{"),
      ("a'b", "\"a'b\""),
      ("a'b#", "'a'\\''b#'"),
      ("a#'b", "'a#'\\''b'"),
      ("a'=", "'a'\\''='"),
      ("a'!", "'a'\\''!'"),
      ("a\n'\tb", "'a'$'\\n'\\'''$'\\t''b'"),
    ] {
    assert_eq(@quoting.shell_name(input, profile=CBytes), expected)
  }
}

///|
test "forced quotes and colons affect file names and C byte diagnostics" {
  assert_eq(@quoting.shell_word("a'b"), "\"a'b\"")
  assert_eq(@quoting.shell_word("a\tb"), "'a\tb'")
  assert_eq(@quoting.shell_name("plain", force=true), "'plain'")
  assert_eq(@quoting.shell_name("a:b", colon=true), "'a:b'")
  assert_eq(@quoting.shell_escape(b"a:b"), "a:b")
  assert_eq(@quoting.shell_escape(b"a:b", colon=true), "'a:b'")
  assert_eq(@quoting.shell_escape(b"plain", force=true), "'plain'")
  assert_eq(@quoting.shell_escape(b"\x00\xff"), "''$'\\000\\377'")
  assert_eq(@quoting.shell_name("中", profile=Utf8), "中")
  assert_eq(@quoting.shell_name("中", profile=CBytes), "''$'\\344\\270\\255'")
}
