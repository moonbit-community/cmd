///|
test "Windows directory operands keep drive and UNC roots and their native separators" {
  for
    path in [
      "D:\\a\\cmd\\cmd\\test-reports\\functional/case/work/dest", "C:\\temp\\new\\backups",
      "C:/", "z:\\", "C:/work\\temp", "\\\\server\\share\\temp", "//server/share\\new",
      ".\\a\\tab\\form", "..\\next\\build",
    ] {
    for unquote in [true, false] {
      assert_true(
        read_directory_name(path, unquote~, windows=true) is Path(parsed) &&
        parsed == path,
      )
    }
  }
}

///|
test "GNU directory escapes still apply to ordinary relative and POSIX names" {
  for windows in [true, false] {
    assert_true(
      read_directory_name("\\141", unquote=true, windows~) is Path("a"),
    )
    assert_true(
      read_directory_name("\\377", unquote=true, windows~) is BytePath(b"\xff"),
    )
    assert_true(
      read_directory_name("\\141", unquote=false, windows~) is Path("\\141"),
    )
  }
  assert_true(
    read_directory_name("/tmp/\\141", unquote=true, windows=false)
    is Path("/tmp/a"),
  )
}
