///|
test "Windows filesystem operands preserve drive-relative, rooted and UNC paths" {
  for
    (parent, name, expected) in [
      ("C:", "file", "C:file"),
      ("C:\\dir", "c:child", "C:\\dir\\child"),
      ("C:\\dir", "D:child", "D:child"),
      ("C:\\dir", "\\child", "C:\\child"),
      ("C:\\dir", "D:\\child", "D:\\child"),
      ("\\\\server\\share\\dir", "\\child", "\\\\server\\share\\child"),
      (
        "\\\\server\\share\\link\\..", "child", "\\\\server\\share\\link\\..\\child",
      ),
    ] {
    assert_eq(windows_path_in(parent, name), expected)
  }
}
