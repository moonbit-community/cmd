///|
async test "URL lists skip non-UTF-8 comments and reject unrepresentable URLs" {
  let reader = @io.MemoryReader(writer => {
    writer.write(b"  #\xff\nhttp://example.test/\nhttp://example.test/\xff\n")
  })
  defer reader.close()
  let urls : Array[String] = []
  try read_url_list(reader, url => urls.push(url)) catch {
    @utf8.Malformed::_ => ()
    error => raise error
  } noraise {
    _ => fail("expected a non-UTF-8 URL to be rejected")
  }
  assert_eq(urls, ["http://example.test/"])
}

///|
test "config quoting and separators preserve option values" {
  assert_eq(
    config_arguments(
      "# comment\nheader = \"X-Test: one\\ttwo\"\nurl: http://example.test/\nsilent\n",
    ),
    [
      "--header", "X-Test: one\ttwo", "--url", "http://example.test/", "--silent",
    ],
  )
  assert_eq(
    config_arguments("--header \"X: \\\"quoted\\\"\\\\tail\"\nuser=\"u:p\"\n"),
    ["--header", "X: \"quoted\"\\tail", "--user", "u:p"],
  )
  for
    text in [
      "header\nurl=http://example.test/", "silent = yes", "unknown = value",
    ] {
    try config_arguments(text) catch {
      ConfigLineError(_, _) => ()
      error => raise error
    } noraise {
      _ => fail("invalid config accepted")
    }
  }
}

///|
async fn expand_config(
  args : ArrayView[String],
  read : async (String) -> String,
  depth : Int32,
) -> Array[String] {
  let output : Array[String] = []
  expand_config_into(output, args, read, depth)
  output
}

///|
async test "included config arguments retain URL and last-option order" {
  let read : async (String) -> String = path => {
    match path {
      "outer" => "url=http://first.test/\nsilent\nconfig=inner\n"
      "inner" => "header=\"X-Test: nested\"\nurl=http://second.test/\n"
      _ => fail("unexpected config path")
    }
  }
  let args = expand_config(
    ["-qKouter", "--no-silent", "http://third.test/", "--", "-literal"],
    read,
    0,
  )
  let options = parse_options(args)
  assert_eq(options.urls, [
    "http://first.test/", "http://second.test/", "http://third.test/", "-literal",
  ])
  assert_false(options.global.silent)
  assert_eq(options.headers, [@netops.http_header("X-Test", "nested")])
  assert_eq(expand_config(["-o", "-K", "--header=K:value"], read, 0), [
    "-o", "-K", "--header", "K:value",
  ])
}

///|
async test "recursive config loading stops before opening the next file" {
  let reads = Ref(0)
  try
    expand_config(
      ["-K", "loop"],
      _ => {
        reads.val += 1
        "config=loop"
      },
      0,
    )
  catch {
    ConfigOptionError(_, _) => assert_eq(reads.val, MAX_CONFIG_DEPTH)
    error => raise error
  } noraise {
    _ => fail("recursive config accepted")
  }
}

///|
async test "an attached value on a flag still allows the following config to be read" {
  let args = expand_config(
    ["--silent=ignored", "-K", "request"],
    file => {
      assert_eq(file, "request")
      "http1.0\nurl=https://example.test/"
    },
    0,
  )
  let options = parse_options(args)
  assert_true(options.global.silent)
  assert_true(options.http_version is Http10)
  assert_eq(options.urls, ["https://example.test/"])
}

///|
async test "invalid options stop before later config input is read" {
  let reads = Ref(0)
  for
    args in [
      ["-q", "--missing-option", "-K", "-"],
      ["-q", "--retry", "invalid", "-K", "-"],
      ["-q", "--retry", "invalid", "--retry", "0", "-K", "-"],
      ["-q", "--no-http1.0", "-K", "-"],
      ["-q", "--max-time", "invalid", "-H", "@-"],
    ] {
    try
      expand_config(
        args,
        _ => {
          reads.val += 1
          ""
        },
        0,
      )
    catch {
      ConfigOptionError("--missing-option", "is unknown")
      | ConfigOptionError(
        "--no-http1.0",
        "the given option cannot be reversed with a --no- prefix",
      )
      | UsageError(_) => assert_eq(reads.val, 0)
      error => raise error
    } noraise {
      _ => fail("invalid option accepted")
    }
  }
  try config_arguments("retry=invalid\nretry=0") catch {
    ConfigLineError("retry", "expected a proper numerical parameter") => ()
    error => raise error
  } noraise {
    _ => fail("invalid value was overwritten")
  }
  try
    expand_config(
      ["-q", "-I", "--no-head", "-K", "-"],
      _ => {
        reads.val += 1
        ""
      },
      0,
    )
  catch {
    OptionConflict("--no-head") => assert_eq(reads.val, 0)
    error => raise error
  } noraise {
    _ => fail("conflicting methods accepted")
  }
}

///|
async test "next shares the final global controls and keeps each group's headers local" {
  let data = RequestData::new()
  let options = default_options()
  let args = []
  let file_headers : Set[Int32] = Set([])
  expand_config_into(
    args,
    [
      "-sZ", "--parallel-max", "4", "-H", "X-First: yes", "https://first.test/",
      "--next", "-K", "second",
    ],
    _ => {
      "no-silent\nshow-error\nheader = \"X-Second: yes\"\nurl = https://second.test/\n"
    },
    0,
    options~,
    data~,
    file_headers~,
  )
  let last = parse_options(args, data~, options~, file_headers~)
  let first = data.groups[0]
  assert_false(first.global.silent)
  assert_true(first.global.show_error)
  assert_true(last.global.parallel)
  assert_eq(last.global.concurrency, 4)
  assert_eq(first.headers, [@netops.http_header("X-First", "yes")])
  assert_eq(last.headers, [@netops.http_header("X-Second", "yes")])
}

///|
async test "header files number only active lines between command line headers" {
  let args = []
  let file_headers : Set[Int32] = Set([])
  expand_config_into(
    args,
    ["-H", "A: first", "-H", "@file", "-H", "D: last"],
    _ => "B: two\n\n# ignored\n C: three\n",
    0,
    file_headers~,
  )
  let options = parse_options(args, file_headers~)
  assert_eq(options.headers, [
    @netops.http_header("A", "first"),
    @netops.http_header_bytes("B", b"two"),
    @netops.http_header_bytes("C", b"three"),
    @netops.http_header("D", "last"),
  ])
}
