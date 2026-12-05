///|
test "directory headers quote operands and retain original option spelling" {
  assert_eq(
    command_prefix([
      "-rN", "--label", "old file", "--label=new", "left", "right",
    ]),
    "diff -rN --label 'old file' '--label=new'",
  )
  assert_eq(@quoting.shell_word("a'b"), "\"a'b\"")
  assert_eq(@quoting.c_name("left space/a file"), "\"left space/a file\"")
  assert_eq(@quoting.c_name("a\tb"), "\"a\\tb\"")
  assert_eq(@quoting.c_name("caf\u00e9", profile=CBytes), "\"caf\\303\\251\"")
  assert_eq(path_parts("left/name"), ("left", "name"))
}

///|
test "diagnostic paths use GNU C shell escaping" {
  assert_eq(@quoting.shell_name("plain/name"), "plain/name")
  assert_eq(@quoting.shell_name("missing left"), "'missing left'")
  assert_eq(@quoting.shell_name("missing'quote"), "\"missing'quote\"")
  assert_eq(
    @quoting.shell_name("missing'quote=complex"),
    "'missing'\\''quote=complex'",
  )
  assert_eq(@quoting.shell_name("tab\there"), "'tab'$'\\t''here'")
  assert_eq(@quoting.shell_name("line\nhere"), "'line'$'\\n''here'")
  assert_eq(@quoting.shell_name("é", profile=CBytes), "''$'\\303\\251'")
  assert_eq(@quoting.shell_name("#missing"), "'#missing'")
  assert_eq(@quoting.c_name("has space"), "\"has space\"")
}
