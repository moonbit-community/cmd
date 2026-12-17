///|
fn serial_fixture(fixture : @harness.Case) -> Bool {
  @harness.is_network_case(fixture) ||
  fixture.delay_ms.unwrap_or(0) > 0 ||
  fixture.observe
  .unwrap_or([])
  .any(kind => ["atime", "mtime", "ctime"].contains(kind))
}

///|
async fn run_scheduled_tasks(
  cases : Array[@harness.Case],
  jobs : Int32,
  execute : async (@harness.Case) -> Unit,
  serial~ : (@harness.Case) -> Bool = serial_fixture,
) -> Unit {
  guard jobs > 0 else { fail("job limit must be positive") }
  let independent : Array[async () -> Unit] = []
  let ordered : Array[@harness.Case] = []
  for fixture in cases {
    if serial(fixture) {
      ordered.push(fixture)
    } else {
      independent.push(() => execute(fixture))
    }
  }
  ignore(@async.all(independent, max_concurrent=jobs))
  for fixture in ordered {
    execute(fixture)
  }
}

///|
// One scenario execution produces one result using its selectable case ID.
fn append_scenario_reports(
  reports : Array[@harness.CaseReport],
  fixture : @harness.Case,
  report : @harness.CaseReport,
) -> Unit {
  @harness.append_report(reports, { ..report, id: fixture.id, })
}

///|
// Only reviewed scenarios with private directories, servers and process state
// opt into concurrency. Every event still executes its own steps in order.
async fn run_scenario_batch(
  cases : Array[@harness.Case],
  reports : Array[@harness.CaseReport],
  jobs : Int32,
  execute : async (@harness.Case) -> @harness.CaseReport,
) -> Unit {
  run_scheduled_tasks(
    cases,
    jobs.min(4),
    fixture => append_scenario_reports(reports, fixture, execute(fixture)),
    serial=fixture => fixture.isolated != Some(true),
  )
}
