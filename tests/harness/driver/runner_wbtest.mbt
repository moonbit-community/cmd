///|
using @filesystem {type OpenStdinObservation, open_stdin_observation_failures}

///|
async test "oracle equality cannot substitute for independent local assertions" {
  let root = @fs.tmpdir(prefix="mooncmd-oracle-local-contract-")
  defer @fs.rmdir(root, recursive=true)
  let fixture : OracleCase = @json.from_json({
    "id": "local-contract",
    "command": "cat",
    "args": [],
    "files": [],
    "environment": {},
    "normalizations": [],
    "comparison": "contract",
    "expected_status": 0,
    "expected_stdout_text": "expected\n",
    "expected_stderr_text": "",
    "expected_files": [{ "path": "kept", "content_text": "expected" }],
  })
  @fs.write_file(root + "/kept", b"expected")
  let output : @harness.RunResult = {
    status: 0,
    stdout: b"expected\n",
    stderr: b"",
  }
  let checked = check_oracle_candidate_contract(
    fixture,
    fixture,
    output,
    root,
    [],
    "",
  )
  assert_eq(checked.failures, [])
  assert_true(
    checked.files is Some([{ path: "kept", content: b"expected", .. }]),
  )
  guard checked.local_contract is Some(receipt) else {
    fail("missing actual local receipt")
  }
  assert_true(receipt.passed)
  assert_eq(
    receipt.definition_sha256,
    @harness.json_digest(ToJson::to_json(fixture)),
  )
  assert_true(
    receipt.observations.contains("type") &&
    receipt.observations.contains("content"),
  )
  let wrong_bytes = check_oracle_candidate_contract(
    fixture,
    fixture,
    { ..output, stdout: b"same wrong candidate and oracle\n", },
    root,
    [],
    "",
  )
  assert_false(wrong_bytes.failures.is_empty())
  assert_true(wrong_bytes.local_contract is Some({ passed: false, .. }))
  @fs.write_file(root + "/kept", b"same wrong candidate and oracle file")
  let wrong_file = check_oracle_candidate_contract(
    fixture,
    fixture,
    output,
    root,
    [],
    "",
  )
  assert_false(wrong_file.failures.is_empty())
  assert_true(wrong_file.local_contract is Some({ passed: false, .. }))
  let runtime = {
    ..fixture,
    expected_files: None,
    expected_stdout_text: None,
    expected_stdout_json: Some({ "value": 7 }),
  }
  let resolved = @harness.resolve_runtime_contract(runtime, root)
  let wrong_json = check_oracle_candidate_contract(
    runtime,
    resolved,
    { ..output, stdout: b"{\"value\":8}", },
    root,
    [],
    "",
  )
  assert_false(wrong_json.failures.is_empty())
  assert_true(wrong_json.local_contract is Some({ passed: false, .. }))
  let differential_only = { ..fixture, comparison: Some("differential"), }
  assert_true(
    check_oracle_candidate_contract(
      differential_only,
      differential_only,
      output,
      root,
      [],
      "",
    ).local_contract
    is None,
  )
}

///|
test "both sides must retain every required diagnostic fragment" {
  let fixture : OracleCase = @json.from_json({
    "id": "find-debug",
    "command": "find",
    "args": [],
    "files": [],
    "environment": {},
    "normalizations": [],
    "expected_status": 0,
    "expected_stderr_contains": "launched PID=",
    "expected_stderr_contains_all": ["exit status 0"],
    "diagnostic_reason": "The child process ID varies.",
  })
  let candidate : @harness.RunResult = {
    status: 0,
    stdout: b"",
    stderr: b"launched PID=7 exit status 0",
  }
  let errors = []
  compare_oracle_streams(
    fixture,
    candidate,
    { ..candidate, stderr: b"launched PID=9 exit status 0", },
    ".",
    ".",
    errors,
  )
  assert_eq(errors, [])
  compare_oracle_streams(
    fixture,
    candidate,
    { ..candidate, stderr: b"launched PID=9", },
    ".",
    ".",
    errors,
  )
  assert_false(errors.is_empty())
}

///|
test "byte differences identify offset and length" {
  assert_true(first_byte_difference(b"abc", b"axc").contains("at 1"))
  assert_true(first_byte_difference(b"abc", b"abcx").contains("length differs"))
}

///|
test "open stdin observations reject deadlines cleanup errors and missing exit" {
  let observed : OpenStdinObservation = {
    run: {
      output: { status: 1, stdout: b"", stderr: b"rejected\n", },
      timed_out: false,
      cleanup_error: None,
    },
    exited_before_stdin_close: true,
  }
  assert_eq(open_stdin_observation_failures(observed), [])
  assert_eq(
    open_stdin_observation_failures({
      ..observed,
      run: { ..observed.run, timed_out: true, },
    }),
    ["child exceeded the open-stdin deadline"],
  )
  assert_eq(
    open_stdin_observation_failures({
      ..observed,
      run: { ..observed.run, cleanup_error: Some("wait failed"), },
    }),
    ["child cleanup failed: wait failed"],
  )
  assert_eq(
    open_stdin_observation_failures({
      ..observed,
      exited_before_stdin_close: false,
    }),
    ["exit was not observed before closing stdin"],
  )
  assert_eq(
    open_stdin_observation_failures({
      run: {
        ..observed.run,
        timed_out: true,
        cleanup_error: Some("wait failed"),
      },
      exited_before_stdin_close: false,
    }).length(),
    3,
  )
}

///|
test "one scenario execution preserves its selectable ID and failure" {
  let fixture : @harness.Case = @json.from_json({
    "id": "shared",
    "command": "sh",
    "args": [],
    "files": [],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
  })
  let reports : Array[@harness.CaseReport] = []
  let base = @harness.suite_report("scenario:shared", "wasm", 0L, [
    "observed failure",
  ])
  append_scenario_reports(reports, fixture, base)
  assert_eq(reports.length(), 1)
  assert_eq(reports[0].id, "shared")
  assert_eq(reports[0].result, "fail")
  assert_eq(reports[0].detail, "observed failure")
}

///|
async test "unisolated scenario scheduler stays serial with eight requested jobs" {
  let fixture : @harness.Case = @json.from_json({
    "id": "serial",
    "command": "sh",
    "args": [],
    "files": [],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
  })
  let cases = Array::makei(8, index => { ..fixture, id: "serial-\{index}", })
  let reports : Array[@harness.CaseReport] = []
  let active = Ref(0)
  let peak = Ref(0)
  let events : Array[String] = []
  run_scenario_batch(cases, reports, 8, fixture => {
    active.val += 1
    peak.val = Int32::max(peak.val, active.val)
    events.push("start:" + fixture.id)
    // Yield while the scenario owns shared state, so a parallel scheduler
    // would expose overlapping executions without timing assertions.
    @async.sleep(1)
    assert_eq(active.val, 1)
    events.push("finish:" + fixture.id)
    active.val -= 1
    @harness.suite_report("scenario:" + fixture.id, "wasm", @async.now(), [])
  })
  assert_eq(peak.val, 1)
  assert_eq(active.val, 0)
  assert_eq(reports.length(), 8)
  assert_eq(events.length(), 16)
  for index = 0; index < cases.length(); index = index + 1 {
    assert_eq(events[index * 2], "start:serial-\{index}")
    assert_eq(events[index * 2 + 1], "finish:serial-\{index}")
    assert_eq(reports[index].id, "serial-\{index}")
  }
}

///|
async test "shared metadata preserves fixed expectations, selection and probe counts" {
  let plain : @harness.Case = @json.from_json({
    "id": "pinned",
    "command": "cat",
    "args": ["--version"],
    "files": [],
    "environment": {},
    "normalizations": [],
    "expected_status": 0,
    "comparison": "contract",
    "expected_stdout_text": "cat wrong\n",
    "expected_stderr_text": "",
  })
  let metadata = { ..plain, comparison: Some("metadata"), id: "metadata:cat", }
  let oracle = { ..plain, id: "upstream", oracle: Some(true), }
  let cases = [plain, metadata, oracle]
  for
    special in [
      { ..plain, stdin_text: Some("unread"), },
      { ..plain, cwd: Some("sub"), },
      { ..plain, environment: { "CONFIG": "missing" }, },
      { ..plain, timeout_ms: Some(10), },
      { ..plain, args: ["-V"], },
      { ..plain, host_platforms: Some(["posix"]), },
    ] {
    assert_false(shareable_metadata(special))
  }
  assert_true(
    shared_metadata_contracts([plain], ["metadata", "contract"]).is_empty(),
  )
  assert_true(shared_metadata_contracts(cases, ["contract"]).is_empty())
  let shared = shared_metadata_contracts(cases, [
    "contract", "oracle", "metadata",
  ])
  assert_eq(shared["cat"].map(f => f.id), ["pinned"])
  let root = @fs.tmpdir(prefix="mooncmd-shared-metadata-")
  defer @fs.rmdir(root, recursive=true)
  let version = @harness.metadata_version("cat")
  let calls : Array[String] = []
  let reports = metadata_reports("cat", ".", "wasm", root, [plain], probe=(
    _,
    _,
    args,
    _,
    _,
  ) => {
    calls.push(args[0])
    let text = if args == ["--help"] {
      "Usage: cat --help --version\n"
    } else {
      "cat " + version + "\n"
    }
    ({ status: 0, stdout: @utf8.encode(text), stderr: b"", }, true)
  })
  assert_eq(calls, ["--help", "--version"])
  assert_eq(reports.map(row => (row.id, row.result)), [
    ("metadata:cat", "pass"),
    ("pinned", "fail"),
  ])
  assert_true(reports[1].detail.contains("stdout bytes differ"))
  assert_true(@fs.exists(reports[1].evidence.unwrap()))
  for unavailable in [true, false] {
    let dir = @fs.tmpdir(prefix="mooncmd-independent-probes-")
    defer @fs.rmdir(dir, recursive=true)
    let correct = {
      ..plain,
      expected_stdout_text: Some("cat " + version + "\n"),
    }
    let checks = metadata_reports("cat", ".", "wasm", dir, [correct], probe=(
      _,
      _,
      args,
      _,
      _,
    ) => {
      if unavailable && args == ["--help"] {
        fail("help observer unavailable")
      }
      let is_version = args == ["--version"]
      let output = if is_version {
        "cat " + version + "\n"
      } else {
        "Usage: cat --help --version\n"
      }
      ({ status: 0, stdout: @utf8.encode(output), stderr: b"", }, is_version)
    })
    assert_eq(checks[0].result, if unavailable { "infra" } else { "fail" })
    assert_eq(checks[1].result, "pass")
  }
}

///|
async test "isolated scenario concurrency respects the requested limit and four task ceiling" {
  let fixture : @harness.Case = @json.from_json({
    "id": "isolated",
    "command": "curl",
    "args": [],
    "files": [],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
    "isolated": true,
  })
  for jobs in [1, 2, 8] {
    let cases = Array::makei(8, index => { ..fixture, id: "isolated-\{index}", })
    let reports : Array[@harness.CaseReport] = []
    let active = Ref(0)
    let peak = Ref(0)
    run_scenario_batch(cases, reports, jobs, fixture => {
      active.val += 1
      peak.val = peak.val.max(active.val)
      @async.sleep(1)
      active.val -= 1
      @harness.suite_report(fixture.id, "wasm", @async.now(), [])
    })
    assert_eq(peak.val, jobs.min(4))
    assert_eq(active.val, 0)
    assert_eq(reports.length(), cases.length())
  }
}
