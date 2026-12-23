///|
fn Matcher::next_match(
  self : Matcher,
  line : String,
  position : Int32,
) -> (Int32, Int32)? {
  self.search(@bytere.bytes(line), false)(position)
}

///|
test "trailing assertions preserve overlapping candidates, byte offsets and anchors" {
  let options = { ..streaming_options(), syntax: Perl, }
  for profile in [@textwidth.CBytes, Utf8] {
    let pair = compile_matcher(["aa(?=b)"], options, profile~)
    assert_eq(pair.next_match("aaab", 0), Some((1, 3)))
    assert_false(pair.matches_record(b"aaa", false))
    let last = compile_matcher(["a(?!b)"], options, profile~)
    assert_eq(last.next_match("aba", 0), Some((2, 3)))
    let end = compile_matcher(["a(?=$)"], options, profile~)
    assert_eq(end.next_match("aa", 0), Some((1, 2)))
    let anchored = compile_matcher(["a(?=^b)"], options, profile~)
    assert_false(anchored.matches_record(b"ab", false))
  }
  let unicode = compile_matcher(["界(?=面)"], options, profile=Utf8)
  assert_eq(unicode.search(@utf8.encode("界界面"), false)(0), Some((3, 6)))
}

///|
test "lookahead rejects repetitions, nested assertions, unclosed or nonfinal groups" {
  let options = { ..streaming_options(), syntax: Perl, }
  for
    pattern in [
      "a+(?=a)", "a(?=b*)", "a(?=b(?=c))", "a(?=b", "a(?=b)c", "(?<=a)b",
    ] {
    try compile_matcher([pattern], options) catch {
      GrepError(_) => ()
      error => raise error
    } noraise {
      _ => fail("unexpectedly accepted " + pattern)
    }
  }
}
