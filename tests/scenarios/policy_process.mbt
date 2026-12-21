///|
async fn check_split_filter_process_policy(
  run : PolicyRun,
  failures : Array[String],
) -> Unit {
  let args = @harness.expand_args(
    ["-b", "1", "--filter=${PRINTENV_CHILD} FILE"],
    run.work,
  )
  let policy_name = "split-filter-process.json"
  let policy_path = root_path(run.work, policy_name)
  let policy : Map[String, Json] = { "fs": { "read": [Json(run.work)] } }
  @fs.write_text(policy_path, Json::object(policy).stringify())
  let denied = run.invoke(policy_name, "split", args, stdin=b"x")
  record_result(
    denied.status != 0 &&
    denied.stdout.is_empty() &&
    @harness.contains_bytes(denied.stderr, "blocked process"),
    "split: filter must report host process denial (status=\{denied.status}, stdout=\{denied.stdout}, stderr=\{denied.stderr})",
    failures,
  )
  policy["process"] = {
    "allow": [
      {
        "program": Json(@harness.option_child_path()),
        "args_prefix": ["--option-test-helper", "printenv", "FILE"],
      },
    ],
  }
  @fs.write_text(policy_path, Json::object(policy).stringify())
  let allowed = run.invoke(policy_name, "split", args, stdin=b"x")
  record_result(
    stdout_is(allowed, b"xaa\n") && allowed.stderr.is_empty(),
    "split: allowed filter must run the external child with FILE (status=\{allowed.status}, stdout=\{allowed.stdout}, stderr=\{allowed.stderr})",
    failures,
  )
}

///|
async fn check_process_and_network_policy(
  run : PolicyRun,
  failures : Array[String],
) -> Unit {
  let makefile = root_path(run.work, "makefile")
  check_split_filter_process_policy(run, failures)
  let env_setup = run.invoke("deny-all.json", "env", ["-C"])
  record_result(
    env_setup.status == 125,
    "env: Wasm setup failure must return 125",
    failures,
  )
  let env_denied = run.invoke("read-workspace.json", "env", ["echo", "denied"])
  record_result(
    env_denied.status == 126,
    "env: denied Wasm child must return 126",
    failures,
  )
  let env_missing = run.invoke("process-missing.json", "env", [
    "mooncmd-command-that-does-not-exist",
  ])
  record_result(
    env_missing.status == 127,
    "env: missing Wasm child must return 127",
    failures,
  )
  expect_denied(
    run,
    "read-workspace.json",
    "env",
    ["-i", "echo", "denied"],
    None,
    failures,
  )
  expect_denied(
    run,
    "process-echo.json",
    "env",
    ["-C", root_path(run.work, "policy"), "echo", "denied-cwd"],
    None,
    failures,
  )
  expect_denied(
    run,
    "read-workspace.json",
    "xargs",
    ["-n", "1", "echo"],
    Some(b"denied\n"),
    failures,
  )
  let find = run.invoke("read-workspace.json", "find", [
    root_path(run.work, "policy"),
    "-maxdepth",
    "1",
    "-type",
    "f",
    "-print",
  ])
  record_result(
    find.status == 0 && @harness.contains_bytes(find.stdout, "input.jsonl"),
    "find: allowed metadata traversal mismatch",
    failures,
  )
  for (terminator, status) in [(";", 0), ("+", 1)] {
    let denied_exec = run.invoke("read-workspace.json", "find", [
      root_path(run.work, "policy"),
      "-maxdepth",
      "0",
      "-exec",
      "echo",
      "{}",
      terminator,
    ])
    record_result(
      denied_exec.status == status &&
      denied_exec.stdout.is_empty() &&
      @harness.contains_bytes(denied_exec.stderr, "blocked process spawn") &&
      @harness.contains_bytes(denied_exec.stderr, "Permission denied"),
      "find: process denial must prevent child output and preserve '\{terminator}' exit semantics (status=\{denied_exec.status}, stdout=\{denied_exec.stdout}, stderr=\{denied_exec.stderr})",
      failures,
    )
  }
  expect_denied(
    run,
    "read-workspace.json",
    "find",
    [root_path(run.work, "policy"), "-maxdepth", "1", "-type", "f", "-delete"],
    None,
    failures,
  )
  expect_denied(
    run,
    "read-workspace.json",
    "timeout",
    ["1s", "echo", "denied"],
    None,
    failures,
  )
  expect_denied(
    run,
    "read-workspace.json",
    "sh",
    ["-c", "printenv CMD_PROCESS_DENIAL"],
    None,
    failures,
  )
  // printf is now interpreted locally and needs no process permission.
  // Exercise an actual external command for the process-denial assertion.
  @fs.write_binary(
    makefile, b".PHONY: all\nall:\n\t@printenv CMD_PROCESS_DENIAL\n",
  )
  expect_denied(
    run,
    "read-workspace.json",
    "make",
    ["-s", "-f", makefile],
    None,
    failures,
  )
  @fs.write_binary(makefile, b".PHONY: all\nall:\n\t@printf policy-make-ok\n")
  // Use the controlled MoonBit child; Windows does not provide an external
  // echo executable independently of the runner's shell and PATH.
  let child = @harness.option_child_path()
  let child_args = [child, "--option-test-helper", "printf", "%s\\n"]
  let process_policy : Json = {
    "allow": [
      {
        "program": Json(child),
        "args_prefix": ["--option-test-helper", "printf", "%s\\n"],
      },
    ],
  }
  let allowed_policy = "process-child.json"
  let allowed_cwd_policy = "process-child-cwd.json"
  @fs.write_text(
    root_path(run.work, allowed_policy),
    ({ "process": process_policy } : Json).stringify(),
  )
  @fs.write_text(
    root_path(run.work, allowed_cwd_policy),
    ({ "fs": { "read": [Json(run.work)] }, "process": process_policy } : Json).stringify(),
  )
  let env = run.invoke(
    allowed_policy,
    "env",
    ["-i", ..child_args, "process-policy-ok"],
  )
  record_result(
    stdout_is(env, b"process-policy-ok\n"),
    "env: allowed process output mismatch: status=\{env.status}, stdout=\{env.stdout}, stderr=\{env.stderr}",
    failures,
  )
  let env_cwd = run.invoke(
    allowed_cwd_policy,
    "env",
    ["-C", root_path(run.work, "policy"), ..child_args, "cwd-policy-ok"],
  )
  record_result(
    stdout_is(env_cwd, b"cwd-policy-ok\n"),
    "env: -C must use the policy-visible child working directory: status=\{env_cwd.status}, stdout=\{env_cwd.stdout}, stderr=\{env_cwd.stderr}",
    failures,
  )
  let xargs = run.invoke(
    allowed_policy,
    "xargs",
    ["-n", "1", ..child_args],
    stdin=b"one two\n",
  )
  record_result(
    stdout_is(xargs, b"one\ntwo\n"),
    "xargs: allowed process output mismatch: status=\{xargs.status}, stdout=\{xargs.stdout}, stderr=\{xargs.stderr}",
    failures,
  )
  let xargs_parallel = run.invoke(
    allowed_policy,
    "xargs",
    ["-P", "2", "-n", "1", ..child_args],
    stdin=b"parallel-one parallel-two\n",
  )
  record_result(
    xargs_parallel.status == 0 &&
    @harness.contains_bytes(xargs_parallel.stdout, "parallel-one") &&
    @harness.contains_bytes(xargs_parallel.stdout, "parallel-two"),
    "xargs: bounded parallel output mismatch: status=\{xargs_parallel.status}, stdout=\{xargs_parallel.stdout}, stderr=\{xargs_parallel.stderr}",
    failures,
  )
  let find_exec = run.invoke(
    allowed_cwd_policy,
    "find",
    [
      root_path(run.work, "policy"),
      "-maxdepth",
      "0",
      "-exec",
      ..child_args,
      "{}",
      ";",
    ],
  )
  record_result(
    find_exec.status == 0 && @harness.contains_bytes(find_exec.stdout, "policy"),
    "find: allowed child output mismatch: status=\{find_exec.status}, stdout=\{find_exec.stdout}, stderr=\{find_exec.stderr}",
    failures,
  )
  if @harness.command_available("timeout") {
    let timeout = run.invoke(
      allowed_policy,
      "timeout",
      ["1s", ..child_args, "timeout-policy-ok"],
    )
    record_result(
      stdout_is(timeout, b"timeout-policy-ok\n"),
      "timeout: allowed process output mismatch: status=\{timeout.status}, stdout=\{timeout.stdout}, stderr=\{timeout.stderr}",
      failures,
    )
  }
  let sh = run.invoke("process-printf.json", "sh", [
    "-c", "printf '%s' \"$(printf policy-shell-ok)\"",
  ])
  record_result(
    stdout_is(sh, b"policy-shell-ok"),
    "sh: allowed process output mismatch: status=\{sh.status}, stdout=\{sh.stdout}, stderr=\{sh.stderr}",
    failures,
  )
  let make = run.invoke("process-printf.json", "make", ["-s", "-f", makefile])
  record_result(
    stdout_is(make, b"policy-make-ok"),
    "make: allowed process output mismatch: status=\{make.status}, stdout=\{make.stdout}, stderr=\{make.stderr}",
    failures,
  )
  expect_denied(
    run,
    "net-deny.json",
    "curl",
    ["http://127.0.0.1:1/"],
    None,
    failures,
  )
  expect_denied(
    run,
    "net-deny.json",
    "wget",
    ["http://127.0.0.1:1/"],
    None,
    failures,
  )
}
