///|
async fn free_interval_cancellation(
  work : String,
  root : String,
  args : Array[String],
) -> Unit {
  let result = @harness.run_with_deadline(
    @harness.command_program(),
    @harness.command_args(root, "free", args),
    2500,
    cwd=work,
    extra_env={ "LC_ALL": "C" },
  )
  assert_true(result.timed_out)
  assert_eq(result.cleanup_error, None)
  assert_eq(result.output.stderr, b"")
  let rows = @utf8.decode(result.output.stdout)
    .split("\n")
    .filter(s => s.has_prefix("SwapUse "))
    .count()
  assert_true(rows >= 2)
}

///|
async fn system_reference(
  work : String,
  root : String,
  name : String,
  args : Array[String],
  timezone? : String,
) -> Unit {
  let locale : Map[String, String] = { "LC_ALL": "C", "POSIXLY_CORRECT": "1" }
  if timezone is Some(zone) {
    locale["TZ"] = zone
  }
  let reference = @harness.run(name, args, stdin=b"", extra_env=locale)
  let candidate = scenario_run(work, root, name, args, extra_env=locale)
  assert_eq(reference.status, 0)
  assert_eq(candidate.status, 0)
  assert_eq(reference.stderr, b"")
  assert_eq(candidate.stderr, b"")
  if name == "free" {
    // RAM counters change while a second process starts. Compare layout and
    // configured totals here; fixed procps snapshots cover every numeric field.
    let actual = @utf8.decode(candidate.stdout).split("\n").to_array()
    let oracle = @utf8.decode(reference.stdout).split("\n").to_array()
    assert_eq(actual.length(), oracle.length())
    for i, expected in oracle {
      let line = actual[i]
      if expected.is_empty() || expected.has_prefix(" ") {
        assert_eq(line, expected)
        continue
      }
      let words = line.split(" ").filter(s => !s.is_empty()).to_array()
      let wanted = expected.split(" ").filter(s => !s.is_empty()).to_array()
      assert_eq(words.length(), wanted.length())
      if expected.has_prefix("SwapUse ") {
        assert_eq(line.length(), expected.length())
        assert_true(line.has_suffix(" "))
        for i = 0; i < words.length(); i = i + 2 {
          assert_eq(words[i], wanted[i])
        }
      } else {
        assert_eq(words[0], wanted[0])
        assert_eq(words[1], wanted[1])
      }
    }
  } else if name == "uptime" && candidate.stdout != reference.stdout {
    // Elapsed minutes can roll over while starting the Wasm runtime.
    let after = @harness.run(name, args, stdin=b"", extra_env=locale)
    assert_eq(candidate.stdout, after.stdout)
  } else {
    assert_eq(candidate.stdout, reference.stdout)
  }
}

///|
async fn named_account_reference(
  work : String,
  root : String,
  command : String,
  args : Array[String],
) -> Unit {
  let services : Map[String, Array[String]] = Map([])
  for line in @fs.read_file("/etc/nsswitch.conf").text().split("\n") {
    let entry = line.split("#").next().unwrap()
    if entry.split(":").to_array() is [name, providers] {
      services[name.trim().to_owned()] = providers
        .trim()
        .split(" ")
        .flat_map(s => s.split("\t"))
        .filter(s => !s.is_empty())
        .map(StringView::to_owned)
        .to_array()
    }
  }
  let groups = services.get("group").unwrap_or([])
  let providers = services.get("initgroups").unwrap_or(groups)
  let actual = scenario_run(work, root, command, args, extra_env={
    "LC_ALL": "C",
  })
  let error = if !(services.get("passwd") is Some(["files", ..])) {
    Some("cannot resolve passwd through the configured name service")
  } else if !(providers is ["files"]) {
    Some(
      "cannot enumerate supplementary groups through the configured name service",
    )
  } else if !(groups is ["files", ..]) {
    Some("cannot resolve group through the configured name service")
  } else {
    None
  }
  match error {
    None => {
      let original = @harness.run(command, args, stdin=b"", extra_env={
        "LC_ALL": "C",
      })
      assert_eq(original.status, 0)
      assert_eq(actual.status, original.status)
      assert_eq(actual.stdout, original.stdout)
      assert_eq(actual.stderr, original.stderr)
    }
    Some(error) => {
      assert_eq(actual.status, 1)
      assert_eq(actual.stdout, b"")
      let users = args.filter(arg => arg == "root").length()
      assert_eq(
        @harness.scenario_text(actual.stderr),
        (command + ": " + error + "\n").repeat(users),
      )
    }
  }
}
