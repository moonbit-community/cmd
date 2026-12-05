///|
test "filename patterns preserve malformed bytes in bracket expressions" {
  let glob = @fswalk.Glob::from_bytes(b"[\xffa]*")
  assert_true(glob.matches("apple"))
  assert_false(glob.matches("banana"))
  assert_false(@fswalk.Glob::from_bytes(b"\xef\xbb\xbf*").matches("apple"))
}

///|
test "literal exclusion arguments unescape punctuation and retain a trailing backslash" {
  let filters = @fswalk.Exclusions::new()
  filters.add(b"end\\")
  filters.add(b"star\\*")
  assert_true(filters.matches("end\\"))
  assert_true(filters.matches("star*"))
  assert_false(filters.matches("starred"))
}

///|
test "path wildcards obey component boundaries including quoted slashes and bracket members" {
  let pattern = @fswalk.Glob::compile("a*\\/[ab/]?", match_slash=false)
  assert_true(pattern.matches("alpha/ab"))
  assert_false(pattern.matches("alpha/x/ab"))
  assert_false(pattern.matches("alpha//b"))
  assert_false(@fswalk.Glob::compile("*", match_slash=false).matches("a/b"))
  assert_true(@fswalk.Glob::compile("*").matches("a/b"))
}

///|
test "literal exclusions keep wildcard characters and backslashes" {
  let names = @fswalk.Exclusions::new()
  names.add(b"file\\*", wildcards=false, insensitive=true)
  assert_true(names.matches("FILE\\*"))
  assert_false(names.matches("file*"))
}

///|
test "collating symbols and equivalence classes include their closing delimiter" {
  assert_true(@fswalk.Glob::from_bytes(b"[[=a=]]").matches("a"))
  assert_true(@fswalk.Glob::from_bytes(b"[[.a.]-[.z.]]").matches("k"))
  assert_false(@fswalk.Glob::from_bytes(b"[[.a.]-[.z.]]").matches("A"))
}
