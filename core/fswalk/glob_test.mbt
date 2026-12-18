///|
test "filename patterns preserve malformed bytes in bracket expressions" {
  let glob = @fswalk.Glob::from_bytes(b"[\xffa]*")
  assert_true(glob.matches("apple"))
  assert_false(glob.matches("banana"))
  assert_false(@fswalk.Glob::from_bytes(b"\xef\xbb\xbf*").matches("apple"))
  let filters = @fswalk.Exclusions::new()
  filters.add(b"[\xffa]*")
  filters.add(b"b?")
  assert_true(filters.matches("apple"))
  assert_true(filters.matches("ba"))
  assert_eq(filters.matches("bé"), @fswalk.Glob::compile("b?").matches("bé"))
  assert_false(filters.matches("banana"))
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
  let suffix = @fswalk.Glob::compile("*.mbt")
  assert_true(suffix.matches("main.mbt"))
  assert_false(suffix.matches("main.txt"))
  assert_false(suffix.matches("main.mbt.bak"))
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

///|
test "bracket escapes quote members and range endpoints without adding a backslash" {
  let punctuation = @fswalk.Glob::compile("[a\\-z\\]\\[]")
  for name in ["a", "z", "-", "]", "["] {
    assert_true(punctuation.matches(name), msg=name)
  }
  for name in ["m", "\\", "a]"] {
    assert_false(punctuation.matches(name), msg=name)
  }
  let range = @fswalk.Glob::from_bytes(b"[\\0-\\9[:alpha:]]")
  assert_true(range.matches("5"))
  assert_true(range.matches("A"))
  assert_false(range.matches(":"))
  let negated = @fswalk.Glob::compile("a/[!\\]]", match_slash=false)
  assert_true(negated.matches("a/x"))
  assert_false(negated.matches("a/]"))
  assert_false(negated.matches("a//"))
  let suffix = @fswalk.Glob::compile("[\\\\][[[\\]")
  assert_true(suffix.matches("\\[[[]"))
  assert_false(suffix.matches("\\["))
}

///|
async test "cancelling pattern input keeps complete rules and releases the borrowed reader" {
  @current.with_timeout(5000, () => {
    let (reader, writer) = @io.memory_pipe()
    defer reader.close()
    let rules = @fswalk.Exclusions::new()
    @current.with_task_group() <| group => {
      let task = group.spawn(() => rules.read_patterns(reader))
      writer.write(b" first \t\r\npartial")
      writer.write(b"-rule")
      task.cancel()
      try task.wait() catch {
        @current.WaitedTaskAlreadyCancelled => ()
        error => raise error
      } noraise {
        _ => fail("pattern reader returned before EOF")
      }
      group.spawn_bg(() => {
        defer writer.close()
        writer.write(b"next*\nlast")
      })
      rules.read_patterns(reader)
    }
    assert_true(rules.matches(" first"))
    assert_false(rules.matches("partial-rule"))
    assert_true(rules.matches("next-file"))
    assert_true(rules.matches("last"))
  })
}
