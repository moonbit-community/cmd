///|
pub async fn execute_contract(
  fixture : Case,
  root : String,
  report_dir : String,
  http_base? : String,
  retain_success~ : Bool = false,
  observer? : String,
  set_times? : async (Array[String], String?, String?) -> Unit,
) -> CaseReport {
  let start = @async.now()
  let verification = if fixture.expected_rejection is Some(_) {
    "boundary"
  } else {
    "contract"
  }
  let backend = if observer is Some(_) { "observer" } else { "wasm" }
  let base : CaseReport = {
    id: fixture.id,
    command: fixture.command,
    result: "skip",
    verification,
    stage: "platform",
    detail: "case excludes " + host_platform(),
    platform: host_platform(),
    backend,
    source_version: fixture.source_version.unwrap_or("workspace"),
    duration_ms: 0L,
    observations: [],
    missing_observations: [],
    local_contract: None,
    evidence: None,
  }
  let invalid = contract_errors(fixture)
  if !invalid.is_empty() {
    return {
      ..base,
      result: "infra",
      stage: "contract-validation",
      detail: invalid.join("; "),
    }
  }
  if !fixture.platform_applies() {
    return base
  }
  guard safe_relative_path(fixture.id) else { fail("unsafe case ID") }
  let work = report_dir + "/" + case_directory_name(fixture.id)
  @fs.mkdir(work, recursive=true)
  let fixture_root = work + "/work"
  let dimensions = contract_observations(fixture)
  fn failure(result : String, stage : String, detail : String) -> CaseReport {
    {
      ..base,
      result,
      stage,
      detail,
      duration_ms: @async.now() - start,
      evidence: Some(work),
    }
  }
  let mut stage = "fixture"
  let (fixture, before, completed) = try {
    @fs.mkdir(fixture_root)
    prepare_fixture(fixture_root, fixture, http_base?, set_times?)
    let fixture = resolve_runtime_contract(fixture, fixture_root, http_base?)
    let expected = fixture.expected_files.unwrap_or([])
    let before = if fixture.expected_rejection is Some(_) ||
      expected.any(file => file.unchanged == Some(true)) {
      Some(
        snapshot(
          fixture_root,
          observe=dimensions,
          baseline=true,
          preserve_identity=true,
        ),
      )
    } else {
      None
    }
    stage = "candidate"
    let args = expand_args(fixture.args, fixture_root, http_base?)
    let completed = run_with_deadline(
      observer.unwrap_or(command_program()),
      if observer is Some(_) {
        args
      } else {
        command_args(root, fixture.command, args)
      },
      fixture.timeout_ms.unwrap_or(15000),
      stdin=fixture.input(root=fixture_root, http_base?),
      cwd=fixture.working_directory(fixture_root),
      extra_env=controlled_environment(
        expand_environment(fixture.environment, fixture_root, http_base?),
      ),
    )
    (fixture, before, completed)
  } catch {
    error => return failure("infra", stage, error.to_string())
  }
  let observed = completed.output
  async fn retain_failure(
    result : String,
    stage : String,
    detail : String,
  ) -> CaseReport {
    observed.write_evidence(work) catch {
      error =>
        return failure(
          "infra",
          stage,
          detail + "; evidence write failed: " + error.to_string(),
        )
    }
    failure(result, stage, detail)
  }
  if completed.cleanup_error is Some(error) {
    return retain_failure("infra", "cleanup", error)
  }
  if completed.timed_out {
    return retain_failure(
      "fail", "timeout", "runner deadline expired; captured streams are partial",
    )
  }
  let errors : Array[String] = []
  compare_output(fixture, observed, fixture_root, errors, http_base?)
  errors.append(check_runtime_contract(fixture, observed))
  let checked = check_file_effects(
    fixture,
    fixture_root,
    observed,
    dimensions,
    before,
    errors,
    http_base?,
  ) catch {
    error => return retain_failure("infra", "assertion", error.to_string())
  }
  if !errors.is_empty() {
    return retain_failure("fail", "assertion", errors.join("; "))
  }
  if retain_success {
    try {
      observed.write_evidence(work)
      let entries = match checked {
        Some(entries) => {
          if before is Some(_) && dimensions.contains("identity") {
            normalize_identities(entries)
          }
          entries
        }
        None =>
          snapshot(
            fixture_root,
            observe=dimensions,
            content=dimensions.contains("content"),
          )
      }
      @fs.write_file(work + "/snapshot.txt", snapshot_fingerprint(entries))
    } catch {
      error => return failure("infra", "snapshot", error.to_string())
    }
  } else {
    @async.protect_from_cancel(() => @fs.rmdir(work, recursive=true)) catch {
      error => {
        // The fixture may have removed write access from its own directory.
        let fallback = work + ".cleanup-evidence"
        try {
          @fs.mkdir(fallback)
          observed.write_evidence(fallback)
          @fs.write_file(fallback + "/fixture-path.txt", work + "\n")
        } catch {
          write_error =>
            return failure(
              "infra",
              "cleanup",
              error.to_string() +
              "; cleanup evidence write failed: " +
              write_error.to_string(),
            )
        }
        return {
          ..failure("infra", "cleanup", error.to_string()),
          evidence: Some(fallback),
        }
      }
    }
  }
  {
    ..base,
    result: "pass",
    stage: "complete",
    detail: "",
    duration_ms: @async.now() - start,
    observations: ["status", "stdout", "stderr", ..dimensions],
    evidence: if retain_success {
      Some(work)
    } else {
      None
    },
  }
}

///|
async fn RunResult::write_evidence(
  self : RunResult,
  directory : String,
) -> Unit {
  @fs.write_file(directory + "/stdout.bin", self.stdout)
  @fs.write_file(directory + "/stderr.bin", self.stderr)
  @fs.write_file(directory + "/status.txt", self.status.to_string())
}

///|
// Reading file contents can change atime. Use one observation for every
// assertion and for the optional retained evidence.
async fn check_file_effects(
  fixture : Case,
  root : String,
  observed : RunResult,
  dimensions : Array[String],
  before : Array[SnapshotEntry]?,
  errors : Array[String],
  http_base? : String,
) -> Array[SnapshotEntry]? {
  let expected = fixture.expected_files.unwrap_or([])
  if expected.is_empty() && fixture.expected_rejection is None {
    return None
  }
  let after = snapshot(
    root,
    observe=dimensions,
    content=before is Some(_) || dimensions.contains("content"),
    preserve_identity=before is Some(_),
  )
  if fixture.expected_rejection is Some(reason) {
    if !contains_bytes(observed.stderr, reason) {
      errors.push("expected rejection: " + reason)
    }
    if observed.stdout != b"" {
      errors.push("unsupported operation wrote stdout")
    }
    if !snapshots_equal(before.unwrap(), after) {
      errors.push("rejected operation changed fixture")
    }
  }
  if !expected.is_empty() {
    errors.append(
      compare_expected_files(
        expected,
        root,
        after,
        baseline?=before,
        http_base?,
      ),
    )
  }
  Some(after)
}
