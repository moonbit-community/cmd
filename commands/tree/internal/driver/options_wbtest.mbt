///|
async test "tree all never descends dot entries and prunes only selected empty branches" {
  let root = @fs.tmpdir(prefix="mooncmd-tree-options")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  @fs.write_text(root + "/.hidden", "h")
  @fs.mkdir(root + "/empty")
  @fs.mkdir(root + "/sub")
  @fs.write_text(root + "/sub/z.txt", "zz")
  let all = collect_node(root, "root", 0, parse_arguments(["-aL1"]).options)
  assert_eq(all.children.map(node => node.name), [".hidden", "empty", "sub"])
  let pruned = collect_node(
    root,
    "root",
    0,
    parse_arguments(["--prune", "-P", "*.txt"]).options,
  )
  assert_eq(pruned.children.map(node => node.name), ["sub"])
  let counts = node_counts(pruned, root=true, prune=true)
  assert_eq((counts.directories, counts.files), (2, 1))
  let limited = collect_node(
    root,
    "root",
    0,
    parse_arguments(["--filelimit", "1"]).options,
  )
  assert_true(limited.detail is Limited(2))
  assert_eq(limited.children.length(), 0)
  assert_eq(
    node_note(limited, parse_arguments([]).options, true),
    Some("2 entries exceeds filelimit, not opening dir"),
  )
}

///|
async test "unsorted traversal preserves host enumeration even with reverse and grouping" {
  let root = @fs.tmpdir(prefix="tree-unsorted-")
  defer @fs.remove(root, recursive=true)
  for name in ["v10", "a", "v2"] {
    @fs.write_text(root + "/" + name, "")
  }
  @fs.mkdir(root + "/middle")
  let raw = @fswalk.read_directory(root)
  for args in [["-U", "--dirsfirst", "-r"], ["--filesfirst", "--sort=none"]] {
    let result = collect_node(root, "root", 0, parse_arguments(args).options)
    assert_eq(result.children.map(node => node.name), raw)
  }
}

///|
async test "structured tree escapes names title and URL bytes without ANSI color" {
  let leaf : TreeNode = {
    name: "a\"<&\n",
    path: "./a\"<&\n",
    kind: Regular,
    directory: false,
    children: [],
    size: None,
    numbers: no_numbers,
    time: None,
    info: None,
    detail: Plain,
  }
  let root : TreeNode = {
    name: ".",
    path: ".",
    kind: Directory,
    directory: true,
    children: [leaf],
    size: None,
    numbers: no_numbers,
    time: None,
    info: None,
    detail: Plain,
  }
  let options = parse_arguments(["-JC"]).options
  let bytes = @buffer.Buffer()
  let out = TreeOutput::new(chunk => bytes.write_bytesview(chunk[:]))
  render_json([root], options, node_counts(root, root=true), out)
  out.flush()
  let text = @utf8.decode(bytes.to_bytes())
  let value = @json.parse(text)
  assert_true(value is Array(_))
  assert_false(text.contains("\u001b"))
  assert_true(text.contains("a\\\"<&\\n"))
  assert_eq(html_escape("A<&\"title"), "A&lt;&amp;&quot;title")
  assert_eq(url_path("a b\"<&/é"), "a%20b%22%3C%26/%C3%A9")
  let html_bytes = @buffer.Buffer()
  let html = TreeOutput::new(chunk => html_bytes.write_bytesview(chunk[:]))
  let html_options = parse_arguments([
      "-H", "https://example.invalid/?q=\"&", "-T", "<script>",
    ]).options
  render_html([root], html_options, node_counts(root, root=true), html)
  html.flush()
  let rendered = @utf8.decode(html_bytes.to_bytes())
  assert_false(rendered.contains("<script>"))
  assert_true(rendered.contains("<title>&lt;script&gt;</title>"))
  assert_true(rendered.contains("?q=&quot;&amp;./"))
}

///|
async test "all tree formats batch output without retaining the complete rendered listing" {
  let leaf : TreeNode = {
    name: "abcdefghij",
    path: "./abcdefghij",
    kind: Regular,
    directory: false,
    children: [],
    size: None,
    numbers: no_numbers,
    time: None,
    info: None,
    detail: Plain,
  }
  let root : TreeNode = {
    ..leaf,
    name: ".",
    path: ".",
    kind: Directory,
    directory: true,
    children: Array::make(10000, leaf),
  }
  let counts = node_counts(root, root=true)
  assert_eq((counts.directories, counts.files), (1, 10000))
  for
    args in [
      ["--noreport"],
      ["-J", "--noreport"],
      ["-X", "--noreport"],
      ["-H", "https://example.invalid/", "--noreport"],
    ] {
    let options = parse_arguments(args).options
    let mut calls = 0
    let mut maximum = 0
    let mut total = 0
    let output = TreeOutput::new(chunk => {
      calls += 1
      maximum = maximum.max(chunk.length())
      total += chunk.length()
    })
    match options.format {
      Text => render_lines(root, options, output)
      Xml => render_xml([root], options, counts, output)
      Json => render_json([root], options, counts, output)
      Html(_) => render_html([root], options, counts, output)
    }
    output.flush()
    assert_true(calls > 1)
    assert_true(maximum < 67584)
    assert_true(total > 100000)
  }
}

///|
test "tree sizes retain C float32 rounding and report widths" {
  assert_eq(size_text(3L, ExactSize), "           3")
  assert_eq(size_text(3L, HumanSize), "    3")
  assert_eq(size_text(1024L, HumanSize), " 1.0K")
  assert_eq(size_text(1024L, SiSize), " 1.0k")
  assert_eq(size_text(1048576L, HumanSize), " 1.0M")
  assert_eq(size_text(1000000L, SiSize), " 1.0M")
  assert_eq(size_text(1150L, SiSize), " 1.1k")
}

///|
async test "tree uses available public size and rejects unavailable mode predicates" {
  let root = @fs.tmpdir(prefix="mooncmd-tree-boundary")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let observed = try @fs.file_size(root) catch {
    _ => None
  } noraise {
    size => Some(size)
  }
  let options = parse_arguments(["-s"]).options
  match observed {
    None =>
      try collect_node(root, "root", 0, options) catch {
        TreeError(message) => {
          assert_true(message.contains("cannot read size"))
          assert_false(message.contains("@fs."))
        }
      } noraise {
        _ => fail("an unavailable directory size must not be invented")
      }
    Some(size) => {
      let node = collect_node(root, "root", 0, options)
      assert_eq(node.size, Some(size))
      @fs.mkdir(root + "/sub")
      @fs.write_text(root + "/a", "aaa")
      @fs.write_text(root + "/sub/b", "bb")
      let expected = @fs.file_size(root) + @fs.file_size(root + "/sub") + 5L
      let usage = collect_node(
        root,
        "root",
        0,
        parse_arguments(["--du"]).options,
      )
      assert_eq(usage.size, Some(expected))
      let counts = node_counts(usage, root=true, disk_usage=true)
      assert_eq(
        (counts.directories, counts.files, counts.size),
        (2, 2, expected),
      )
    }
  }
  let colors : TreeColors = { codes: { "ex": "0" }, suffixes: [], }
  try require_color_kind(Regular, colors) catch {
    TreeError(message) => assert_true(message.contains("ex"))
  } noraise {
    _ => fail("even ex=0 is an enabled tree predicate")
  }
  require_color_kind(Pipe, colors)
}

///|
test "disk usage report counts aggregate roots without counting descendants twice" {
  let leaf : TreeNode = {
    name: "b",
    path: "sub/b",
    kind: Regular,
    directory: false,
    children: [],
    size: Some(13L),
    numbers: no_numbers,
    time: None,
    info: None,
    detail: Plain,
  }
  let sub : TreeNode = {
    ..leaf,
    name: "sub",
    path: "sub",
    kind: Directory,
    directory: true,
    children: [leaf],
    size: Some(18L),
  }
  let root : TreeNode = {
    ..sub,
    name: ".",
    path: ".",
    children: [sub, { ..leaf, name: "a", size: Some(5L), }],
    size: Some(28L),
  }
  let counts = node_counts(root, root=true, disk_usage=true)
  assert_eq((counts.directories, counts.files, counts.size), (2, 2, 28L))
}
