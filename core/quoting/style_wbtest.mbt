///|
test "literal and shell styles preserve invalid filename bytes" {
  let name = b"a\xff"
  assert_eq(Style::Literal.quote(name, profile=Utf8), name)
  assert_eq(Style::Shell.quote(name, profile=Utf8), name)
  assert_eq(Style::ShellAlways.quote(name, profile=Utf8), b"'a\xff'")
  assert_eq(Style::ShellEscape.quote(name, profile=Utf8), b"'a'$'\\377'")
}

///|
test "conditional outer quotes protect additional characters once" {
  let extra = Set([b'a'])
  assert_eq(Style::CQuote.quote(b"a b", extra~), b"\"\\a b\"")
  assert_eq(Style::CMaybe.quote(b"a b", extra~), b"\"a b\"")
  assert_eq(Style::Shell.quote(b"a'b", extra~), b"\"a'b\"")
  assert_eq(Style::ShellAlways.quote(b"a'b", extra~), b"\"\\a'b\"")
  assert_eq(Style::Escape.quote(b"a b", extra~), b"\\a b")
}

///|
test "locale quoting escapes a complete closing delimiter" {
  let closing = b"\xe2\x80\x99"
  let name = b"a" + closing
  for style in [Style::Locale, Style::CLocale] {
    assert_eq(
      style.quote(name, profile=Utf8),
      b"\xe2\x80\x98a\\" + closing + closing,
    )
  }
  assert_eq(Style::Locale.quote(b"'", profile=CBytes), b"'\\''")
  assert_eq(Style::CLocale.quote(b"'", profile=CBytes), b"\"'\"")
}
