///|
test "declared spellings share option precedence and keep literal operands" {
  let spec = flag("quiet", short='q').with_spellings([
    "-q", "-s", "--quiet", "--silent",
  ])
  let parsed = parse(["--silent", "-sq", "--", "--silent"], [spec])
  assert_eq(parsed.order, ["quiet", "quiet", "quiet"])
  assert_eq(parsed.operands, ["--silent"])
  let short_only = flag("blank-runs", short='w').with_spellings(["-w"])
  try parse(["--blank-runs"], [short_only]) catch {
    CliError(kind=UnknownOption, ..) => ()
    e => raise e
  } noraise {
    _ => fail("accepted an undeclared long spelling")
  }
}

///|
test "optional values attach to their option and preserve bare occurrences" {
  let specs = [optional("time", short='T')]
  let parsed = parse(["--time=x", "--time", "file", "-Ty", "-T"], specs)
  assert_eq(parsed.occurrences["time"], [Some("x"), None, Some("y"), None])
  assert_eq(parsed.operands, ["file"])
}

///|
test "parse option forms and operands" {
  let specs = [
    flag("all", short='a'),
    flag("verbose", short='v'),
    option("output", short='o'),
  ]
  let parsed = parse(["-av", "-ofile", "--output=last", "--", "-a", "-"], specs)
  assert_true(parsed.contains("all"))
  assert_true(parsed.contains("verbose"))
  assert_eq(parsed.last_value("output"), Some("last"))
  assert_eq(parsed.values("output"), ["file", "last"])
  assert_eq(parsed.operands, ["-a", "-"])
  assert_eq(parsed.last_occurrence(["all", "verbose"]), Some("verbose"))
}

///|
test "empty attached and separate long-option values retain command-specific semantics" {
  let specs = [option("sort"), option("pattern")]
  assert_eq(parse(["--sort="], specs).last_value("sort"), Some(""))
  let parsed = parse(["--pattern=", "--sort", ""], specs, nonempty_attached=[
    "sort",
  ])
  assert_eq(parsed.last_value("pattern"), Some(""))
  assert_eq(parsed.last_value("sort"), Some(""))
  try parse(["--sort="], specs, nonempty_attached=["sort"]) catch {
    CliError(kind=MissingOptionValue, option="sort=", ..) => ()
    other => raise other
  } noraise {
    _ => fail("empty attached value must retain its spelling")
  }
}

///|
test "parse rejects missing, unknown, and duplicate options" {
  let specs = [option("output", short='o', repeatable=false)]
  try parse(["--missing"], specs) catch {
    CliError(kind=UnknownOption, ..) => ()
    _ => fail("expected unknown-option error")
  } noraise {
    _ => fail("expected unknown-option error")
  }
  try parse(["-o"], specs) catch {
    CliError(kind=MissingOptionValue, ..) => ()
    _ => fail("expected missing-value error")
  } noraise {
    _ => fail("expected missing-value error")
  }
  try parse(["-oa", "--output=b"], specs) catch {
    CliError(kind=DuplicateOption, ..) => ()
    _ => fail("expected duplicate-option error")
  } noraise {
    _ => fail("expected duplicate-option error")
  }
}

///|
test "GNU choices prefer exact names and group aliases before reporting ambiguity" {
  let groups = [["no", "none"], ["numbered", "num"]]
  assert_eq(gnu_choice("--backup", "no", groups), "no")
  assert_eq(gnu_choice("--backup", "non", groups), "no")
  assert_eq(gnu_choice("--backup", "num", groups), "numbered")
  try gnu_choice("--backup", "n", groups) catch {
    CliError(kind=InvalidValue, message~, ..) =>
      assert_true(message.has_prefix("ambiguous argument"))
    err => raise err
  } noraise {
    _ => fail("n matches two different methods")
  }
}

///|
test "idle timeout accepts fractional seconds" {
  assert_eq(parse_idle_timeout("0.00001"), 1)
  assert_eq(parse_idle_timeout("0.001"), 1)
  assert_eq(parse_idle_timeout("1.5"), 1500)
  assert_eq(parse_idle_timeout("30"), 30000)
  assert_eq(parse_idle_timeout("2147483.647"), 2147483647)
}

///|
test "idle timeout rejects non-positive and invalid values" {
  fn assert_rejected(value : String) raise {
    try parse_idle_timeout(value) catch {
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
  let args = parse(
    ["first", "-vv", "-o", "--value", "middle", "--", "-v"],
    [flag("verbose", short='v'), option("output", short='o')],
    on_operand=(arg, count) => positions.push((arg, count)),
  )
  assert_eq(positions, [("first", 0), ("middle", 3), ("-v", 3)])
  assert_eq(args.order, ["verbose", "verbose", "output"])
}

///|
test "permissive GNU option scanning resumes after malformed options and keeps required values" {
  let seen = []
  let specs = [flag("fast", short='1'), option("suffix", short='S')]
  let operands = scan_gnu_options(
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
    scan_gnu_options(["--fast"], specs, posix=false, ignore_invalid=true, (_, _) => {
      raise CliError(
        kind=InvalidValue,
        option="fast",
        message="visitor rejected option",
      )
    })
  catch {
    CliError(message~, ..) => assert_eq(message, "visitor rejected option")
  } noraise {
    _ => fail("expected visitor error")
  }
}
