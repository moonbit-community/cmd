///|
test "literal and shell styles preserve invalid filename bytes" {
  let name = b"a\xff"
  assert_eq(@quoting.Style::Literal.quote(name, profile=Utf8), name)
  assert_eq(@quoting.Style::Shell.quote(name, profile=Utf8), name)
  assert_eq(@quoting.Style::ShellAlways.quote(name, profile=Utf8), b"'a\xff'")
  assert_eq(
    @quoting.Style::ShellEscape.quote(name, profile=Utf8),
    b"'a'$'\\377'",
  )
}

///|
test "conditional outer quotes protect additional characters once" {
  let extra = Set([b'a'])
  assert_eq(@quoting.Style::CQuote.quote(b"a b", extra~), b"\"\\a b\"")
  assert_eq(@quoting.Style::CMaybe.quote(b"a b", extra~), b"\"a b\"")
  assert_eq(@quoting.Style::Shell.quote(b"a'b", extra~), b"\"a'b\"")
  assert_eq(@quoting.Style::ShellAlways.quote(b"a'b", extra~), b"\"\\a'b\"")
  assert_eq(@quoting.Style::Escape.quote(b"a b", extra~), b"\\a b")
}

///|
test "locale quoting escapes a complete closing delimiter" {
  let closing = b"\xe2\x80\x99"
  let name = b"a" + closing
  for style in [@quoting.Style::Locale, @quoting.Style::CLocale] {
    assert_eq(
      style.quote(name, profile=Utf8),
      b"\xe2\x80\x98a\\" + closing + closing,
    )
  }
  assert_eq(@quoting.Style::Locale.quote(b"'", profile=CBytes), b"'\\''")
  assert_eq(@quoting.Style::CLocale.quote(b"'", profile=CBytes), b"\"'\"")
}

///|
test "locale quote preserves apostrophe backslash and C byte escapes" {
  assert_eq(@quoting.locale_quote(b"a'b"), "'a\\'b'")
  assert_eq(@quoting.locale_quote(b"\\"), "'\\\\'")
  assert_eq(@quoting.locale_quote(b"\xc3\xa9"), "'\\303\\251'")
}

///|
test "C file names quote spaces and backslashes even when c-maybe leaves them bare" {
  assert_eq(@quoting.c_name("", profile=CBytes), "\"\"")
  assert_eq(@quoting.c_name("a b\\c", profile=CBytes), "\"a b\\\\c\"")
  assert_eq(@quoting.CMaybe.quote(b"a b\\c", profile=CBytes), b"a b\\c")
  assert_eq(@quoting.c_name("a\tb", profile=CBytes), "\"a\\tb\"")
  assert_eq(@quoting.c_name("é", profile=Utf8), "é")
  assert_eq(@quoting.c_name("é", profile=CBytes), "\"\\303\\251\"")
}

///|
test "escaping a sliced name looks ahead for a digit only inside the view" {
  let bytes = b"x\x007\x008"
  assert_eq(@quoting.Escape.quote(bytes[1:4], profile=CBytes), b"\\0007\\0")
  assert_eq(@quoting.shell_escape(bytes[1:4]), "''$'\\000''7'$'\\000'")
}
