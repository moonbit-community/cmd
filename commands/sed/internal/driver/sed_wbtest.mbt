///|
async test "sed numeric regex and inverted address ranges" {
  let runtime = sed_test_runtime(@stdio.stdout)
  let commands = @program.compile("2,3p; /a/,/a/!p")
  for i, text in ["a", "b", "c", "d"] {
    assert_eq(commands[0].select_line(i + 1, text, runtime), i == 1 || i == 2)
  }
  for i, text in ["a", "b", "a", "d"] {
    assert_eq(commands[1].select_line(i + 1, text, runtime), i == 3)
  }
}

///|
async fn Command::select_line(
  self : Command,
  n : Int32,
  text : String,
  runtime : Runtime,
) -> Bool {
  self.selected(
    self.first.unwrap(),
    sed_address_input(n),
    Space::from_text(text, true),
    runtime,
  )
}

///|
async test "sed empty patterns use the last executed regular expression" {
  let commands = @program.compile("3s/x/y/; 2s//z/")
  guard commands[1].action is Substitute(Previous, _, _, _, _) else {
    fail("empty pattern was bound statically")
  }
  let runtime = sed_test_runtime(@stdio.stdout)
  runtime.previous = Some(test_pattern("a"))
  assert_eq(
    PatternRef::Previous.resolve(runtime).pattern.find("a").unwrap().end,
    1,
  )
  let range = @program.compile("/a/,3p")[0]
  assert_true(range.select_line(1, "a", runtime))
  runtime.previous = Some(test_pattern("b"))
  assert_true(range.select_line(2, "c", runtime))
  assert_true(
    PatternRef::Previous.resolve(runtime).pattern.find("b") is Some(_),
  )
}

///|
test "sed output records preserve separators termination empty and byte values" {
  for
    (text, terminated, missing, expected) in [
      ("one", true, false, b"one\n"),
      ("one", false, false, b"one"),
      ("one", true, true, b"\none\n"),
      ("one", false, true, b"\none"),
      ("", false, false, b""),
      ("", true, false, b"\n"),
      ("", false, true, b"\n"),
      ("", true, true, b"\n\n"),
      ("\u00ff\u0000\n", true, true, b"\n\xff\x00\n\n"),
    ] {
    let bytes = output_record(Space::from_text(text, terminated), missing)
    assert_eq(bytes.unsafe_reinterpret_as_bytes(), expected)
  }
}

///|
async test "sed numeric ranges close permanently when branch or input skips endpoints" {
  let runtime = sed_test_runtime(@stdio.stdout)
  let range = @program.compile("2,3p")[0]
  // A previous N or a branch can make the first visit occur at line three.
  assert_true(range.select_line(3, "c", runtime))
  assert_false(range.select_line(4, "d", runtime))
  assert_false(range.select_line(3, "c", runtime))
  let skipped = @program.compile("2,3p")[0]
  assert_false(skipped.select_line(4, "d", runtime))
  let backwards = @program.compile("2,1p")[0]
  assert_true(backwards.select_line(2, "b", runtime))
  assert_false(backwards.select_line(3, "c", runtime))
}

///|
fn sed_address_input(number : Int32) -> Input {
  {
    paths: [],
    delimiter: b"\n",
    read_size: @stream.chunk_size,
    index: 0,
    path: "",
    source: None,
    buffer: b"",
    position: 0,
    number,
    status: 0,
    output: @stream.BlockWriter::from_binary(@stdio.stdout),
  }
}

///|
async test "sed inactive last address does not inspect later input" {
  let input = sed_address_input(1)
  input.paths.push("sed-must-not-open-unselected-input")
  let runtime = sed_test_runtime(@stdio.stdout)
  let range = @program.compile("/never/,$p")[0]
  assert_false(
    range.selected(
      range.first.unwrap(),
      input,
      Space::from_text("one", true),
      runtime,
    ),
  )
  assert_eq(input.index, 0)
  assert_eq(input.status, 0)
}

///|
async test "sed read failure retains an already buffered partial record" {
  let reader = @io.MemoryReader(_ => fail("injected input failure"))
  defer reader.close()
  let input = sed_address_input(0)
  input.source = Some({ reader: @stream.ChunkReader::new(reader), file: None, })
  input.buffer = b"partial"
  let line = input.next().unwrap()
  assert_eq(line.data, b"partial")
  assert_false(line.terminated)
  assert_eq(input.status, 2)
  assert_true(input.next() is None)
}

///|
fn test_pattern(source : String) -> PreparedPattern raise {
  match @program.compile("/" + source + "/p")[0].first {
    Some(Search(Explicit(pattern))) => pattern
    _ => fail("missing compiled pattern")
  }
}
