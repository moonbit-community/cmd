///|
async test "cohort direct child wait errors cannot report cancellation success" {
  let calls = Ref(0)
  try
    ignore(
      wait_for_direct_child("tail follow", () => {
        calls.val += 1
        fail("injected wait failure")
      }),
    )
  catch {
    error => {
      assert_true(error.to_string().contains("tail follow"))
      assert_true(error.to_string().contains("injected wait failure"))
    }
  } noraise {
    _ => fail("a failed direct child wait must not pass cancellation")
  }
  assert_eq(calls.val, 1)
  assert_eq(wait_for_direct_child("completed child", () => 124), 124)
}

///|
async test "a failed scenario cannot report completed observations or change its execution ID" {
  let root = @fs.tmpdir(prefix="mooncmd-scenario-failure-")
  defer cleanup_compat_fixture(root)
  let fixture : @harness.Case = @json.from_json({
    "id": "unregistered",
    "command": "cat",
    "args": [],
    "files": [],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
  })
  let report = execute_scenario(fixture, root, root)
  assert_eq(report.id, fixture.id)
  assert_eq(report.result, "infra")
  assert_eq(report.observations, [])
  let marker = report.evidence.unwrap() + "/retained"
  @fs.write_file(marker, b"original")
  let retry = execute_scenario(fixture, root, root)
  assert_eq((retry.result, retry.stage), ("infra", "setup"))
  assert_eq(retry.observations, [])
  assert_eq(@fs.read_file(marker).binary(), b"original")
}

///|
test "scenario timeouts and cleanup are distinct from command diagnostics" {
  let (result, stage, _) = scenario_failure(
    Failure("infrastructure: No such file"),
  )
  assert_eq((result, stage), ("fail", "assertion"))
  let run : @harness.TimedRun = {
    output: { status: 124, stdout: b"", stderr: b"", },
    timed_out: false,
    cleanup_error: None,
  }
  run.require_completion()
  for
    (reference, cleanup, expected) in [
      (false, None, ("fail", "timeout")),
      (true, None, ("infra", "timeout")),
      (false, Some("wait failed"), ("infra", "cleanup")),
    ] {
    let interrupted = { ..run, timed_out: true, cleanup_error: cleanup, }
    try interrupted.require_completion(reference~) catch {
      error => {
        let (result, stage, detail) = scenario_failure(error)
        assert_eq((result, stage), expected)
        if cleanup is Some(message) {
          assert_true(detail.contains(message))
        }
      }
    } noraise {
      _ => fail("interrupted run reported completion")
    }
  }
}
