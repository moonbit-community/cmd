///|
using @harness {
  safe_relative_path,
  snapshot,
  snapshots_equal,
  normalize_text,
  controlled_environment,
}

///|
type OracleCase = @harness.Case

///|
priv struct CandidateContract {
  failures : Array[String]
  local_contract : @harness.LocalContractReceipt?
  files : Array[@harness.SnapshotEntry]?
}

///|
async fn check_oracle_candidate_contract(
  fixture : OracleCase,
  assertion_fixture : OracleCase,
  candidate : @harness.RunResult,
  root : String,
  baseline : Array[@harness.SnapshotEntry],
  http_base : String,
) -> CandidateContract {
  if fixture.comparison != Some("contract") {
    return { failures: [], local_contract: None, files: None, }
  }
  let failures = @harness.check_contract(
    assertion_fixture,
    candidate,
    root,
    http_base~,
  )
  let dimensions = @harness.contract_observations(fixture)
  let expected = assertion_fixture.expected_files.unwrap_or([])
  let observed = fixture.observe.unwrap_or([])
  // Reuse only identical views. Archives use a different payload for the
  // reference, and unchanged files can require raw device/inode values.
  let files = if expected.is_empty() {
    None
  } else if dimensions.all(d => {
      d == "content" || d == "type" || observed.contains(d)
    }) &&
    fixture.expected_rejection is None &&
    !observed.contains("identity") &&
    !fixture.files.any(file => file.readable == Some(false)) &&
    !expected.any(file => {
      file.archive_members is Some(_) || file.tar_records is Some(_)
    }) {
    let entries = snapshot(root, observe=observed)
    failures.append(
      @harness.compare_expected_files(
        expected,
        root,
        entries,
        baseline~,
        http_base~,
      ),
    )
    Some(entries)
  } else {
    failures.append(
      @harness.check_expected_files(
        assertion_fixture,
        root,
        http_base~,
        baseline~,
      ),
    )
    None
  }
  failures.append(@harness.check_runtime_contract(assertion_fixture, candidate))
  {
    failures,
    files,
    local_contract: Some({
      definition_sha256: @harness.json_digest(ToJson::to_json(fixture)),
      passed: failures.is_empty(),
      observations: if failures.is_empty() {
        ["status", "stdout", "stderr", ..dimensions]
      } else {
        []
      },
    }),
  }
}

///|
priv enum OracleVerdict {
  Excluded
  Compared(Array[String])
  CandidateTimeout
  OracleTimeout
  CleanupFailed(String)
  Infrastructure(String)
  OracleUnavailable(String)
}

///|
fn oracle_case_report(
  fixture : OracleCase,
  verdict : OracleVerdict,
  receipt : @harness.LocalContractReceipt?,
  backend : String,
  started : Int64,
  identity : @harness.OracleIdentity,
  directory : String,
) -> @harness.CaseReport {
  let (result, stage, detail) = match verdict {
    Excluded => ("skip", "platform", "case excludes this platform")
    Compared([]) => ("pass", "complete", "")
    Compared(errors) => ("fail", "assertion", errors.join("; "))
    CandidateTimeout =>
      ("fail", "timeout", "candidate-timeout: partial streams retained")
    OracleTimeout =>
      (
        "infra", "timeout", "infrastructure: oracle-timeout: partial streams retained",
      )
    CleanupFailed(error) =>
      ("infra", "cleanup", "infrastructure: cleanup: " + error)
    Infrastructure(error) => ("infra", "infrastructure", error)
    OracleUnavailable(error) => ("infra", "oracle", error)
  }
  let observations = []
  if result == "pass" {
    observations.append(["status", "stdout", "stderr", "content", "type"])
    let extra = match receipt {
      Some(checked) => checked.observations
      None => fixture.observe.unwrap_or([])
    }
    for dimension in extra {
      if !observations.contains(dimension) {
        observations.push(dimension)
      }
    }
  }
  {
    id: fixture.id,
    command: fixture.command,
    result,
    verification: if fixture.expected_rejection is Some(_) {
      "boundary"
    } else {
      "differential"
    },
    stage,
    detail,
    platform: @harness.host_platform(),
    backend,
    source_version: if verdict is Excluded {
      "workspace"
    } else {
      fixture.source_version.unwrap_or(identity.image + "@" + identity.digest)
    },
    duration_ms: @async.now() - started,
    observations,
    missing_observations: if result == "infra" {
      fixture.observe.unwrap_or([])
    } else {
      []
    },
    local_contract: receipt,
    evidence: if result == "pass" || result == "skip" {
      None
    } else {
      Some(directory + "/" + fixture.id)
    },
  }
}
