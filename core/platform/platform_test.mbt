///|
test "filesystem capabilities follow the host and available APIs" {
  let windows = @async.platform is Windows
  assert_eq(@platform.is_windows(), windows)
  assert_eq(@platform.permission_mutation_supported(), !windows)
  assert_eq(@platform.symbolic_link_creation_supported(), !windows)
  assert_false(@platform.permission_reads_supported())
}

///|
test "only Windows normalizes forward slashes in input paths" {
  let path = "//host/share\\dir/file"
  let expected = if @async.platform is Windows {
    "\\\\host\\share\\dir\\file"
  } else {
    path
  }
  assert_eq(@platform.normalize_input_separators(path), expected)
}

///|
test "automatic output stays off without proof of a terminal" {
  for stream in [@platform.Stdin, Stdout, Stderr] {
    assert_false(@platform.terminal_output_enabled(Silent, stream))
    assert_false(@platform.terminal_output_enabled(IfTerminal, stream))
  }
}

///|
test "Windows roots retain the drive or share and one trailing separator" {
  for
    (path, expected) in [
      ("dir/file", ""),
      ("C:dir", "C:"),
      ("C:/dir", "C:/"),
      ("\\dir", "\\"),
      ("\\\\server", "\\"),
      ("///dir", "/"),
      ("//server/share", "//server/share"),
      ("\\\\host\\share\\dir", "\\\\host\\share\\"),
      ("//host//share///dir", "//host//share/"),
      ("\\\\?\\C:\\dir", "\\\\?\\C:\\"),
      ("\\\\.\\pipe\\name", "\\\\.\\pipe\\"),
    ] {
    assert_eq(@platform.windows_root(path), expected[:], msg=path)
  }
}
