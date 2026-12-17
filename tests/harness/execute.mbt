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
  if @fs.exists(work) {
    fail("evidence already exists: \{work}; choose a fresh --report-dir")
  }
  @fs.mkdir(work, recursive=true)
  let fixture_root = work + "/work"
  @fs.mkdir(fixture_root)
  let mut stage = "fixture"
  let errors : Array[String] = []
  let mut outcome = "pass"
  let mut result : RunResult? = None
  let mut checked_files : Array[SnapshotEntry]? = None
  let mut evidence_path = work
  let dimensions = contract_observations(fixture)
  try {
    prepare_fixture(fixture_root, fixture, http_base?, set_times?)
    let fixture = resolve_runtime_contract(fixture, fixture_root, http_base?)
    let expected = fixture.expected_files.unwrap_or([])
    let needs_baseline = fixture.expected_rejection is Some(_) ||
      expected.any(file => file.unchanged == Some(true))
    let before = if needs_baseline {
      snapshot(
        fixture_root,
        observe=dimensions,
        baseline=true,
        preserve_identity=true,
      )
    } else {
      []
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
    let observed = completed.output
    result = Some(observed)
    if completed.cleanup_error is Some(error) {
      outcome = "infra"
      stage = "cleanup"
      errors.push(error)
    } else if completed.timed_out {
      outcome = "fail"
      stage = "timeout"
      errors.push("runner deadline expired; captured streams are partial")
    } else {
      stage = "assertion"
      errors.append(check_contract(fixture, observed, fixture_root, http_base?))
      errors.append(check_runtime_contract(fixture, observed))
      if !expected.is_empty() || fixture.expected_rejection is Some(_) {
        // Reading contents can change atime. Use one observation for every
        // assertion and for the optional retained evidence.
        let after = snapshot(
          fixture_root,
          observe=dimensions,
          content=needs_baseline || dimensions.contains("content"),
          preserve_identity=needs_baseline,
        )
        if fixture.expected_rejection is Some(reason) {
          if !contains_bytes(observed.stderr, reason) {
            errors.push("expected rejection: " + reason)
          }
          if observed.stdout != b"" {
            errors.push("unsupported operation wrote stdout")
          }
          if !snapshots_equal(before, after) {
            errors.push("rejected operation changed fixture")
          }
        }
        if !expected.is_empty() {
          errors.append(
            compare_expected_files(
              expected,
              fixture_root,
              after,
              baseline=before,
              http_base?,
            ),
          )
        }
        if retain_success {
          if needs_baseline && dimensions.contains("identity") {
            normalize_identities(after)
          }
          checked_files = Some(after)
        }
      }
    }
  } catch {
    error => {
      outcome = "infra"
      errors.push(error.to_string())
    }
  }
  if outcome == "pass" && !errors.is_empty() {
    outcome = "fail"
  }
  if outcome != "pass" {
    if result is Some(observed) {
      @fs.write_file(work + "/stdout.bin", observed.stdout)
      @fs.write_file(work + "/stderr.bin", observed.stderr)
    }
  } else if retain_success {
    stage = "snapshot"
    try {
      if result is Some(observed) {
        @fs.write_file(work + "/stdout.bin", observed.stdout)
        @fs.write_file(work + "/stderr.bin", observed.stderr)
        @fs.write_file(work + "/status.txt", observed.status.to_string())
        let entries = match checked_files {
          Some(entries) => entries
          None =>
            snapshot(
              fixture_root,
              observe=dimensions,
              content=dimensions.contains("content"),
            )
        }
        @fs.write_file(work + "/snapshot.txt", snapshot_fingerprint(entries))
      }
    } catch {
      error => {
        outcome = "infra"
        errors.push(error.to_string())
      }
    }
  } else {
    stage = "cleanup"
    @async.protect_from_cancel(() => @fs.rmdir(work, recursive=true)) catch {
      error => {
        outcome = "infra"
        errors.push(error.to_string())
        // The fixture may itself have removed write access from `work`.
        // Preserve the completed candidate result in a sibling directory so
        // cleanup failure cannot erase the only stream/status evidence.
        if result is Some(observed) {
          let fallback = report_dir +
            "/" +
            case_directory_name(fixture.id) +
            ".cleanup-evidence"
          try {
            @fs.mkdir(fallback)
            @fs.write_file(fallback + "/stdout.bin", observed.stdout)
            @fs.write_file(fallback + "/stderr.bin", observed.stderr)
            @fs.write_file(
              fallback + "/status.txt",
              observed.status.to_string(),
            )
            @fs.write_file(fallback + "/fixture-path.txt", work + "\n")
            evidence_path = fallback
          } catch {
            write_error =>
              errors.push(
                "cleanup evidence write failed: " + write_error.to_string(),
              )
          }
        }
      }
    }
  }
  {
    ..base,
    result: outcome,
    stage: if outcome == "pass" {
      "complete"
    } else {
      stage
    },
    detail: errors.join("; "),
    duration_ms: @async.now() - start,
    observations: if outcome == "pass" {
      ["status", "stdout", "stderr", ..dimensions]
    } else {
      []
    },
    evidence: if outcome == "pass" && !retain_success {
      None
    } else {
      Some(evidence_path)
    },
  }
}
