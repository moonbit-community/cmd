///|
async test "workspace fixture failures preserve completed results and infrastructure evidence" {
  for status in [125, 126, 127] {
    assert_true(unexpected_oracle_transport_status(status, 0))
    assert_false(unexpected_oracle_transport_status(status, status))
  }
  assert_false(unexpected_oracle_transport_status(1, 0))
  for phase in ["startup", "cleanup"] {
    let root = @fs.tmpdir(prefix="mooncmd-workspace-lifecycle-")
    defer (@fs.rmdir(root, recursive=true) catch { _ => () })
    let started = @async.now()
    let reports : Array[@harness.CaseReport] = []
    retain_execution_failure(reports, "native", started, () => {
      reports.push({
        ..@harness.suite_report("completed-case", "native", started, []),
        stage: "complete",
      })
      @async.with_task_group(group => {
        if phase == "cleanup" {
          group.add_defer(() => fail("injected fixture cleanup error"))
        } else {
          fail("injected fixture startup error")
        }
      })
    })
    assert_eq(reports.length(), 2)
    assert_eq(reports[0].id, "completed-case")
    assert_eq(reports[0].result, "pass")
    assert_eq(reports[1].result, "infra")
    assert_true(reports[1].detail.contains(phase))
    assert_false(reports[1].semantic_pass())
    assert_eq(reports[1].observations, [])
    @harness.write_reports(root, reports)
    let summary = @fs.read_file(root + "/summary.jsonl")
    let run = @json.parse(@fs.read_file(root + "/run.json").text())
    guard run
      is {
        "passed": 1,
        "failed": 1,
        "skipped": 0,
        "results_sha256": String(digest),
        ..
      } else {
      fail("invalid run metadata")
    }
    assert_eq(digest, @harness.sha256_bytes(summary.binary()))
    let rows : Array[Json] = []
    for line in summary.text().split("\n") {
      if line != "" {
        rows.push(@json.parse(line.to_owned()))
      }
    }
    assert_eq(rows.length(), 2)
    assert_true(
      rows[0]
      is { "id": String("completed-case"), "result": String("pass"), .. },
    )
    assert_true(
      rows[1]
      is {
        "result": String("infra"),
        "verification": String("availability"),
        ..
      },
    )
  }
}
