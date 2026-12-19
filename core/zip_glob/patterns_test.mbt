///|
test "credit chooses the first matching pattern in operand order" {
  let patterns = @zip_glob.Patterns::new(
    ["a*", "a.txt", "b.txt", "*.txt"],
    insensitive=true,
  )
  assert_true(patterns.credit(b"A.TXT"))
  assert_true(patterns.credit(b"B.txt"))
  assert_false(patterns.credit(b"c"))
  assert_eq(patterns.unmatched(), ["a.txt", "*.txt"])
}

///|
test "directory boundaries distinguish single stars, pairs, classes and escapes" {
  for
    (pattern, name, expected) in [
      ("d/**", b"d/", true),
      ("d/*", b"d/a/b", false),
      ("**/*/b", b"d/sub/deep/b", true),
      ("d/?", b"d//", false),
      ("d[/]a", b"d/a", true),
      ("d/*[/]a", b"d/sub/a", false),
      ("d/*\\/a", b"d/sub/a", true),
      ("d/*\\.txt", b"d/a.txt", true),
      ("d/**\\.txt", b"d/a.txt", false),
    ] {
    let patterns = @zip_glob.Patterns::new(
      [pattern],
      insensitive=false,
      stop_dirs=true,
    )
    assert_eq(patterns.matches(name), expected, msg=pattern)
  }
  let ordinary = @zip_glob.Patterns::new(["d/**"], insensitive=false)
  assert_false(ordinary.matches(b"d/"))
}
