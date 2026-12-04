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
