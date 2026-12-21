///|
test "unknown options point to command help without changing value errors" {
  let specs = [@args.option("output", short='o')]
  for
    (arg, expected) in [
      ("--hepl", "unknown option: 'hepl'"),
      ("-Q", "unknown short option: 'Q'"),
    ] {
    try @args.parse([arg], specs) catch {
      error =>
        assert_eq(
          @args.option_diagnostic("sample", error),
          "sample: " +
          expected +
          "\nTry 'sample --help' for more information.\n",
        )
    } noraise {
      _ => fail("accepted unknown option")
    }
  }
  try @args.parse(["-o"], specs) catch {
    error =>
      assert_false(@args.option_diagnostic("sample", error).contains("--help"))
  } noraise {
    _ => fail("missing value was accepted")
  }
}

///|
test "declared spellings share option precedence and keep literal operands" {
  let spec = @args.flag("quiet", short='q').with_spellings([
    "-q", "-s", "--quiet", "--silent",
  ])
  let parsed = @args.parse(["--silent", "-sq", "--", "--silent"], [spec])
  assert_eq(parsed.order, ["quiet", "quiet", "quiet"])
  assert_eq(parsed.operands, ["--silent"])
  let short_only = @args.flag("blank-runs", short='w').with_spellings(["-w"])
  try @args.parse(["--blank-runs"], [short_only]) catch {
    CliError(kind=UnknownOption, ..) => ()
    e => raise e
  } noraise {
    _ => fail("accepted an undeclared long spelling")
  }
}

///|
test "optional values attach to their option and preserve bare occurrences" {
  let specs = [@args.optional("time", short='T')]
  let parsed = @args.parse(["--time=x", "--time", "file", "-Ty", "-T"], specs)
  assert_eq(parsed.occurrences["time"], [Some("x"), None, Some("y"), None])
  assert_eq(parsed.operands, ["file"])
}

///|
test "a supplementary short option consumes one character before its value" {
  let specs = [@args.option("label", short='𐐀').with_spellings(["-𐐀"])]
  let parsed = @args.parse(["-𐐀x"], specs)
  assert_eq(parsed.last_value("label"), Some("x"))
  let seen = []
  let operands = @args.scan_gnu_options(
    ["-𐐀", "y", "-𐐀z"],
    specs,
    posix=false,
    (_, value) => {
      seen.push(value)
      false
    },
  )
  assert_eq(operands, [])
  assert_eq(seen, [Some("y"), Some("z")])
}

///|
test "parse option forms and operands" {
  let specs = [
    @args.flag("all", short='a'),
    @args.flag("verbose", short='v'),
    @args.option("output", short='o'),
  ]
  let parsed = @args.parse(
    ["-a", "-ofile", "-v", "--output=last", "--", "-a", "-"],
    specs,
  )
  assert_true(parsed.contains("all"))
  assert_true(parsed.contains("verbose"))
  assert_eq(parsed.last_value("output"), Some("last"))
  assert_eq(parsed.values("output"), ["file", "last"])
  assert_eq(parsed.ordered_options().collect(), [
    ("all", None),
    ("output", Some("file")),
    ("verbose", None),
    ("output", Some("last")),
  ])
  assert_eq(parsed.operands, ["-a", "-"])
  assert_eq(parsed.last_occurrence(["all", "verbose"]), Some("verbose"))
}

///|
test "empty attached and separate long-option values retain command-specific semantics" {
  let specs = [@args.option("sort"), @args.option("pattern")]
  assert_eq(@args.parse(["--sort="], specs).last_value("sort"), Some(""))
  let parsed = @args.parse(["--pattern=", "--sort", ""], specs, nonempty_attached=[
    "sort",
  ])
  assert_eq(parsed.last_value("pattern"), Some(""))
  assert_eq(parsed.last_value("sort"), Some(""))
  try @args.parse(["--sort="], specs, nonempty_attached=["sort"]) catch {
    CliError(kind=MissingOptionValue, option="sort=", ..) => ()
    other => raise other
  } noraise {
    _ => fail("empty attached value must retain its spelling")
  }
}

///|
test "parse rejects missing, unknown, and duplicate options" {
  let specs = [@args.option("output", short='o', repeatable=false)]
  try @args.parse(["--missing"], specs) catch {
    CliError(kind=UnknownOption, ..) => ()
    _ => fail("expected unknown-option error")
  } noraise {
    _ => fail("expected unknown-option error")
  }
  try @args.parse(["-o"], specs) catch {
    CliError(kind=MissingOptionValue, ..) => ()
    _ => fail("expected missing-value error")
  } noraise {
    _ => fail("expected missing-value error")
  }
  try @args.parse(["-oa", "--output=b"], specs) catch {
    CliError(kind=DuplicateOption, ..) => ()
    _ => fail("expected duplicate-option error")
  } noraise {
    _ => fail("expected duplicate-option error")
  }
}

///|
test "GNU choices prefer exact names and group aliases before reporting ambiguity" {
  let groups = [["no", "none"], ["numbered", "num"]]
  assert_eq(@args.gnu_choice("--backup", "no", groups), "no")
  assert_eq(@args.gnu_choice("--backup", "non", groups), "no")
  assert_eq(@args.gnu_choice("--backup", "num", groups), "numbered")
  try @args.gnu_choice("--backup", "n", groups) catch {
    CliError(kind=InvalidValue, message~, ..) =>
      assert_true(message.has_prefix("ambiguous argument"))
    err => raise err
  } noraise {
    _ => fail("n matches two different methods")
  }
}

///|
test "idle timeout accepts fractional seconds" {
  assert_eq(@args.parse_idle_timeout("0.00001"), 1)
  assert_eq(@args.parse_idle_timeout("0.001"), 1)
  assert_eq(@args.parse_idle_timeout("1.5"), 1500)
  assert_eq(@args.parse_idle_timeout("30"), 30000)
  assert_eq(@args.parse_idle_timeout("2147483.647"), 2147483647)
}

///|
test "idle timeout rejects non-positive and invalid values" {
  fn assert_rejected(value : String) raise {
    try @args.parse_idle_timeout(value) catch {
      CliError(kind=InvalidValue, ..) => ()
      _ => fail("expected invalid-value error")
    } noraise {
      _ => fail("expected timeout value to be rejected")
    }
  }
  assert_rejected("0")
  assert_rejected("-1")
  assert_rejected("not-a-number")
  assert_rejected("nan")
  assert_rejected("inf")
  assert_rejected("2147483.648")
  assert_rejected("1e100")
}

///|
test "operand positions count option occurrences and preserve literal arguments" {
  let positions = []
  let args = @args.parse(
    ["first", "-vv", "-o", "--value", "middle", "--", "-v"],
    [@args.flag("verbose", short='v'), @args.option("output", short='o')],
    on_operand=(arg, count) => positions.push((arg, count)),
  )
  assert_eq(positions, [("first", 0), ("middle", 3), ("-v", 3)])
  assert_eq(args.order, ["verbose", "verbose", "output"])
}

///|
test "permissive GNU option scanning resumes after malformed options and keeps required values" {
  let seen = []
  let specs = [@args.flag("fast", short='1'), @args.option("suffix", short='S')]
  let operands = @args.scan_gnu_options(
    ["--absent", "-Q1", "--fast=x", "--suf", "-1", "name", "--fa", "-S"],
    specs,
    posix=false,
    ignore_invalid=true,
    (name, value) => {
      seen.push((name, value))
      false
    },
  )
  assert_eq(operands, ["name"])
  assert_eq(seen, [("fast", None), ("suffix", Some("-1")), ("fast", None)])
  try
    @args.scan_gnu_options(
      ["--fast"],
      specs,
      posix=false,
      ignore_invalid=true,
      (_, _) => {
        raise CliError(
          kind=InvalidValue,
          option="fast",
          message="visitor rejected option",
        )
      },
    )
  catch {
    CliError(message~, ..) => assert_eq(message, "visitor rejected option")
  } noraise {
    _ => fail("expected visitor error")
  }
}

///|
test "an exact long name wins over earlier prefixes and aliases share a meaning" {
  let specs = [
    @args.flag("verbose").with_spellings(["--verbose", "--verbosity"]),
    @args.flag("version"),
    @args.flag("ver"),
    @args.flag("verify"),
  ]
  let seen = []
  let operands = @args.scan_gnu_options(
    ["--ver", "--verb", "--veri", "--verify"],
    specs,
    posix=false,
    exact_only=["--verify"],
    ignore_invalid=true,
    (name, _) => {
      seen.push(name)
      false
    },
  )
  assert_eq(seen, ["ver", "verbose", "verify"])
  assert_eq(operands, [])
  try
    @args.scan_gnu_options(["--ve"], specs, posix=false, (_, _) => false)
  catch {
    CliError(kind=InvalidValue, message~, ..) =>
      assert_eq(
        message, "option '--ve' is ambiguous; possibilities: '--verbose' '--version' '--ver' '--verify'",
      )
    other => raise other
  } noraise {
    _ => fail("ambiguous prefix must report alternatives in declaration order")
  }
}

///|
test "POSIX scanning stops at the first operand and a visitor can stop within a cluster" {
  let specs = [@args.flag("help", short='h'), @args.flag("quiet", short='q')]
  let seen = []
  let operands = @args.scan_gnu_options(
    ["-q", "-", "--", "-h"],
    specs,
    posix=true,
    on_operand=word => seen.push(word),
    (name, _) => {
      seen.push(name)
      false
    },
  )
  assert_eq(operands, ["-", "--", "-h"])
  assert_eq(seen, ["quiet", "-", "--", "-h"])
  let (flags, files) = @args.parse_gnu_flags(
    ["a", "-hqX", "b"],
    specs,
    posix=false,
    stop=["help"],
  )
  assert_true(flags.contains("help"))
  assert_false(flags.contains("quiet"))
  assert_eq(files, ["a"])
}

///|
test "GNU diagnostics name the matching alias and required values can consume the terminator" {
  let specs = [
    @args.option("output", short='o').with_spellings(["--destination", "-o"]),
  ]
  let seen = []
  let operands = @args.scan_gnu_options(
    ["-o", "--", "--des="],
    specs,
    posix=false,
    (name, value) => {
      seen.push((name, value))
      false
    },
  )
  assert_eq(operands, [])
  assert_eq(seen, [("output", Some("--")), ("output", Some(""))])
  try
    @args.scan_gnu_options(["--des"], specs, posix=false, (_, _) => false)
  catch {
    CliError(kind=MissingOptionValue, option="--destination", ..) => ()
    other => raise other
  } noraise {
    _ => fail("missing value must name the long spelling")
  }
}
