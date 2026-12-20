///|
/// Keep completed rows when shared fixture startup or teardown aborts a suite.
/// The outer runner still serializes these rows and the explicit infrastructure
/// result with one run metadata record.
async fn retain_execution_failure(
  reports : Array[@harness.CaseReport],
  backend : String,
  started : Int64,
  execute : async () -> Unit,
) -> Unit {
  execute() catch {
    error =>
      @harness.append_report(
        reports,
        runner_failure(
          "execution-infrastructure",
          "execution-lifecycle",
          backend,
          started,
          error.to_string(),
        ),
      )
  }
}

///|
fn runner_failure(
  name : String,
  stage : String,
  backend : String,
  started : Int64,
  detail : String,
) -> @harness.CaseReport {
  {
    id: "runner:" + name,
    command: "runner",
    result: "infra",
    verification: "availability",
    stage,
    detail,
    platform: @harness.host_platform(),
    backend,
    source_version: "workspace",
    duration_ms: @async.now() - started,
    observations: [],
    missing_observations: [],
    local_contract: None,
    evidence: None,
  }
}

///|
// A task group stops its no_wait children before running the group defers.
// Register the TLS directory before startup so a missing certificate or a
// cancelled handshake cannot leave it behind, even if no URL was returned.
async fn with_network_fixtures(
  cases : Array[@harness.Case],
  fixture_directory : String,
  execute : async (String?, String?) -> Unit,
) -> Unit {
  @async.with_task_group(group => {
    let http = if cases.any(item => item.platform_applies() && item.needs_http()) {
      let (_, reader, url) = @harness.spawn_http_fixture_process(group)
      group.add_defer(() => reader.close())
      Some(url)
    } else {
      None
    }
    let https = if cases.any(item => {
        item.platform_applies() && item.needs_https()
      }) {
      let root = @fs.tmpdir(prefix="mooncmd-https-")
      group.add_defer(() => @fs.remove(root, recursive=true))
      let (_, url) = @harness.spawn_https_fixture_process(
        group,
        root,
        fixture_directory~,
      )
      Some(url)
    } else {
      None
    }
    execute(http, https)
  })
}
