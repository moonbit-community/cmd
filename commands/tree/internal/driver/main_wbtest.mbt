///|
test "tree option parsing defaults to current directory" {
  let invocation = parse_arguments([])
  assert_eq(invocation.roots, ["."])
  assert_false(invocation.options.all)
  assert_false(invocation.options.directories_only)
  assert_false(invocation.options.full_path)
  assert_eq(invocation.options.level, None)
  assert_false(invocation.options.no_report)
}

///|
test "tree option parsing keeps the last level and supports clusters" {
  let invocation = parse_arguments([
    "-adf", "-L2", "--level", "3", "--noreport", "root",
  ])
  assert_true(invocation.options.all)
  assert_true(invocation.options.directories_only)
  assert_true(invocation.options.full_path)
  assert_eq(invocation.options.level, Some(3))
  assert_true(invocation.options.no_report)
  assert_eq(invocation.roots, ["root"])
}

///|
test "tree rejects negative levels" {
  try parse_arguments(["-L", "-1"]) catch {
    TreeError(message) => assert_true(message.contains("Invalid level"))
    error => raise error
  } noraise {
    _ => fail("negative level must be rejected")
  }
}

///|
async test "tree rendering uses deterministic C locale branches" {
  let root : TreeNode = {
    name: ".",
    path: ".",
    kind: Directory,
    directory: true,
    children: [
      {
        name: "a",
        path: "./a",
        kind: Directory,
        directory: true,
        children: [],
        size: None,
        numbers: no_numbers,
        time: None,
        info: None,
        detail: Plain,
      },
      {
        name: "b",
        path: "./b",
        kind: Regular,
        directory: false,
        children: [],
        size: None,
        numbers: no_numbers,
        time: None,
        info: None,
        detail: Plain,
      },
    ],
    size: None,
    numbers: no_numbers,
    time: None,
    info: None,
    detail: Plain,
  }
  let bytes = @buffer.Buffer()
  let output = TreeOutput::new(chunk => bytes.write_bytesview(chunk[:]))
  render_lines(
    root,
    parse_arguments(["--noreport", "--charset=ascii"]).options,
    output,
  )
  output.flush()
  assert_eq(@utf8.decode(bytes.to_bytes()), ".\n|-- a\n`-- b\n")
}

///|
async test "terminal links escape path punctuation without changing the visible label" {
  let root = @fs.tmpdir(prefix="mooncmd-tree-links-")
  defer @fs.remove(root, recursive=true)
  @fs.write_text(root + "/f+g", "")
  let options = parse_arguments([
      "--hyperlink", "--authority=.", "--scheme=https://",
    ]).options
  let bytes = @buffer.Buffer()
  let output = TreeOutput::new(chunk => bytes.write_bytesview(chunk[:]))
  render_lines(collect_node(root, root, 0, options), options, output)
  output.flush()
  let text = @utf8.decode(bytes.to_bytes())
  assert_true(text.has_prefix("\u001b]8;;https:///"))
  assert_true(text.contains("/f%2Bg\u001b\\f+g\u001b]8;;\u001b\\"))
}
