///|
pub(all) suberror ScenarioError {
  ScenarioInfrastructure(String)
  ScenarioCleanup(String)
  CandidateTimeout
  ReferenceTimeout
}

///|
pub fn TimedRun::require_completion(
  self : TimedRun,
  reference~ : Bool = false,
) -> Unit raise ScenarioError {
  if self.cleanup_error is Some(error) {
    raise ScenarioCleanup(
      if self.timed_out {
        "after timeout: " + error
      } else {
        error
      },
    )
  }
  if self.timed_out {
    if reference {
      raise ReferenceTimeout
    }
    raise CandidateTimeout
  }
}

///|
pub fn suite_report(
  name : String,
  backend : String,
  start : Int64,
  failures : Array[String],
) -> CaseReport {
  {
    id: name,
    command: "suite",
    result: if failures.is_empty() {
      "pass"
    } else {
      "fail"
    },
    verification: if name == "policy" {
      "boundary"
    } else {
      "contract"
    },
    stage: "assertion",
    detail: failures.join("; "),
    platform: host_platform(),
    backend,
    source_version: "workspace",
    duration_ms: @async.now() - start,
    observations: ["status", "stdout", "stderr", "file-content"],
    missing_observations: [],
    local_contract: None,
    evidence: None,
  }
}
