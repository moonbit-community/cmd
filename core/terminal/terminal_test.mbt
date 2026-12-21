///|
test "terminfo dl uses the parameterized slot even without dl1" {
  let entry = @terminfo.empty()
  entry.strings[@terminfo.str_index["parm_delete_line"]] = Some(b"delete%p1%d")
  assert_eq(@terminal.capability(entry, "dl", ["3"], true), b"delete3")
  try @terminal.capability(entry, "dl1", [], true) catch {
    @terminal.TerminalError(1, "") => ()
    err => raise err
  } noraise {
    _ => fail("dl1 should be absent")
  }
}

///|
test "a termcap string alias cannot turn a numeric terminfo query into a template" {
  let entry = @terminfo.empty()
  entry.strings[@terminfo.str_index["arrow_key_map"]] = Some(b"arrow keys")
  assert_false(@terminal.is_string_capability(entry, "ma"))
  assert_eq(@terminal.capability(entry, "ma", [], true), b"-1\n")
  assert_true(@terminal.is_string_capability(entry, "OTma"))
  assert_eq(@terminal.capability(entry, "OTma", [], true), b"arrow keys")
}

///|
test "a terminal type consumes a version-like argument before option scanning resumes" {
  let specs = [
    @args.option("terminal", short='T'),
    @args.flag("curses-version", short='V'),
  ]
  for args in [["-T", "-V", "-VZ"], ["--terminal", "-V", "-VZ"]] {
    let parsed = @terminal.arguments(args, specs)
    assert_eq(parsed.last_value("terminal"), Some("-V"))
    assert_true(parsed.contains("curses-version"))
  }
  let parsed = @terminal.arguments(["-TV", "--", "-V"], specs)
  assert_eq(parsed.last_value("terminal"), Some("V"))
  assert_eq(parsed.operands, ["-V"])
}

///|
test "palette components return the byte offset of the unescaped delimiter" {
  let bytes = b"*.x\\=y=\\x141\\101\\:^?:tail"
  guard @terminal.palette_component(bytes, 1, stop_at_equals=true)
    is Some((key, index)) else {
    fail("missing selector")
  }
  assert_eq(key, b".x=y")
  assert_eq(index, 6)
  assert_eq(
    @terminal.palette_component(bytes, index + 1),
    Some((b"AA:\x7f?", bytes.length() - 5)),
  )
  assert_eq(@terminal.palette_component(b"a=b:c", 0), Some((b"a=b", 3)))
  for invalid in [b"\\", b"^", b"^1"] {
    assert_true(@terminal.palette_component(invalid, 0) is None)
  }
}

///|
test "descriptor inspection rejects non-standard descriptors before host access" {
  for fd in [-1, 3] {
    try @terminal.descriptor_kind(fd) catch {
      @terminal.TerminalError(2, _) => ()
      err => raise err
    } noraise {
      _ => fail("accepted non-standard descriptor")
    }
  }
}
