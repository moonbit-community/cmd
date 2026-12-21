///|
async fn expect_denied(
  run : PolicyRun,
  policy : String,
  command : String,
  args : Array[String],
  stdin : Bytes?,
  failures : Array[String],
) -> Unit {
  if !@harness.command_available(command) {
    return
  }
  let result = run.invoke(policy, command, args, stdin?)
  record_result(
    result.status != 0 && !result.stderr.is_empty(),
    "\{command}: policy must deny operation (status=\{result.status}, stderr=\{result.stderr})",
    failures,
  )
  record_result(
    !@harness.contains_bytes(result.stdout, "policy-fixture"),
    "\{command}: denied operation leaked fixture contents",
    failures,
  )
}

///|
async fn expect_allowed(
  run : PolicyRun,
  command : String,
  args : Array[String],
  expected : Bytes,
  failures : Array[String],
) -> Unit {
  let result = run.invoke("read-workspace.json", command, args)
  record_result(
    stdout_is(result, expected),
    "\{command}: allowed read output mismatch",
    failures,
  )
}

///|
async fn expect_allowed_contains(
  run : PolicyRun,
  command : String,
  args : Array[String],
  needle : String,
  failures : Array[String],
) -> Unit {
  let result = run.invoke("read-workspace.json", command, args)
  record_result(result.status == 0, "\{command}: allowed read failed", failures)
  record_result(
    @harness.contains_bytes(result.stdout, needle),
    "\{command}: allowed read output missing '\{needle}': \{result.stdout}",
    failures,
  )
}

///|
async fn check_runtime_policy(
  run : PolicyRun,
  failures : Array[String],
) -> Unit {
  let input = root_path(run.work, "policy/runtime-input")
  @fs.write_binary(input, b"policy-fixture\n")
  let zero = root_path(run.work, "policy/runtime-zero")
  @fs.write_binary(zero, b"second\x00first\x00first\x00")
  let list = root_path(run.work, "policy/runtime-list")
  @fs.write_binary(list, @utf8.encode("policy/runtime-input\u0000"))
  expect_denied(run, "deny-all.json", "cat", [input], None, failures)
  expect_allowed(run, "cat", [input], b"policy-fixture\n", failures)
  expect_denied(
    run,
    "deny-all.json",
    "jqlog",
    ["-f", root_path(run.work, "policy/input.jsonl"), ".message"],
    None,
    failures,
  )
  let jqlog = run.invoke("read-workspace.json", "jqlog", [
    "-f",
    root_path(run.work, "policy/input.jsonl"),
    ".message",
  ])
  record_result(
    stdout_is(jqlog, b"\"policy-fixture\"\n"),
    "allowed jqlog output mismatch",
    failures,
  )
  expect_denied(run, "deny-all.json", "cmp", [input, input], None, failures)
  expect_denied(
    run,
    "deny-all.json",
    "grep",
    ["policy-fixture", input],
    None,
    failures,
  )
  expect_denied(
    run,
    "deny-all.json",
    "ls",
    [root_path(run.work, "policy")],
    None,
    failures,
  )
  expect_denied(
    run,
    "deny-all.json",
    "find",
    [root_path(run.work, "policy"), "-maxdepth", "0"],
    None,
    failures,
  )
  expect_denied(run, "deny-all.json", "sha256sum", [input], None, failures)
  expect_denied(run, "deny-all.json", "head", ["-z", zero], None, failures)
  expect_denied(run, "deny-all.json", "sort", ["-z", zero], None, failures)
  expect_denied(run, "deny-all.json", "uniq", ["-z", zero], None, failures)
  expect_denied(run, "deny-all.json", "wc", ["-L", input], None, failures)
  expect_allowed(
    run,
    "grep",
    ["policy-fixture", input],
    b"policy-fixture\n",
    failures,
  )
  expect_allowed(
    run,
    "find",
    [root_path(run.work, "policy"), "-maxdepth", "0"],
    @utf8.encode(root_path(run.work, "policy") + "\n"),
    failures,
  )
  expect_allowed_contains(
    run,
    "ls",
    [root_path(run.work, "policy")],
    "runtime-input",
    failures,
  )
  expect_allowed_contains(run, "sha256sum", [input], "runtime-input", failures)
  let cmp = run.invoke("read-workspace.json", "cmp", [input, input])
  record_result(
    cmp.status == 0,
    "cmp: allowed identical inputs failed",
    failures,
  )
  expect_allowed(
    run,
    "head",
    ["-z", zero],
    b"second\x00first\x00first\x00",
    failures,
  )
  expect_allowed(
    run,
    "sort",
    ["-z", zero],
    b"first\x00first\x00second\x00",
    failures,
  )
  // Windows needs an explicitly provisioned temporary environment to reach
  // the filesystem write check instead of aborting during path lookup.
  let sort_spill = run.invoke(
    "read-workspace-temp-env.json",
    "sort",
    [],
    stdin=@utf8.encode("a\n".repeat(524288)),
  )
  record_result(
    sort_spill.status == 2 &&
    sort_spill.stdout.is_empty() &&
    @harness.contains_bytes(sort_spill.stderr, "blocked file write"),
    "sort must report host temporary-write denial before emitting output (status=\{sort_spill.status}, stdout_bytes=\{sort_spill.stdout.length()}, stderr=\{sort_spill.stderr})",
    failures,
  )
  let fragments = @fs.tmpdir(prefix="cli-resource-policy-")
  defer @dir.remove(fragments, recursive=true)
  for
    (command, args) in [
      ("column", ["-t"]),
      ("csplit", ["-s", "-f", fragments + "/part-", "-", "2"]),
      ("tac", []),
    ] {
    let spool = run.invoke(
      "read-workspace-temp-env.json",
      command,
      args,
      stdin=b"first\nsecond\n",
    )
    record_result(
      spool.status != 0 &&
      spool.stdout.is_empty() &&
      @harness.contains_bytes(spool.stderr, "blocked file write"),
      "\{command} must report host temporary-write denial before emitting output (status=\{spool.status}, stdout_bytes=\{spool.stdout.length()}, stderr=\{spool.stderr})",
      failures,
    )
  }
  record_result(
    @fs.readdir(fragments).is_empty(),
    "temporary-write denial must not create csplit fragments",
    failures,
  )
  expect_allowed(
    run,
    "uniq",
    ["-z", "-s1", "-w1", zero],
    b"second\x00first\x00",
    failures,
  )
  expect_allowed(
    run,
    "wc",
    ["-L", input],
    @utf8.encode("14 " + input + "\n"),
    failures,
  )
  let listed = run.invoke("read-workspace.json", "wc", [
    "-l", "--files0-from", list,
  ])
  record_result(
    stdout_is(listed, @utf8.encode("1 policy/runtime-input\n")),
    "wc: policy-visible --files0-from output mismatch",
    failures,
  )
}
