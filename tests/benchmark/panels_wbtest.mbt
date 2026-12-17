///|
fn panel_test_report(metric : Json, args~ : Array[String] = []) -> Json raise {
  let workload : FunctionalWorkload = @json.from_json({
    "id": "required",
    "command": "cat",
    "reference_behavior_id": "case:cat",
    "recipe": "real-input",
    "args": Json(args),
  })
  let row = {
    ..failed_functional_row(workload, ""),
    status: "checked",
    probe: Some(metric),
  }
  // Exercise the actual producer's derived field encoding, not a hand-written
  // approximation of Option's standalone JSON representation.
  {
    "schema": 3,
    "sampled": true,
    "probe_pairs": 9,
    "passed": true,
    "artifact_integrity": true,
    "rows": ToJson::to_json([row]),
  }
}

///|
test "required panels consume actual serialized rows and reject independent gate failures" {
  let metric = probe_summary(
    Array::make(9, { candidate_us: 10.0, upstream_us: 10.0, }),
    9,
    true,
  )
  let report = panel_test_report(metric)
  assert_true(
    report is { "rows": [{ "probe": { "complete": True, .. }, .. }], .. },
  )
  assert_true(
    combine_panel_windows(report, report, ["required"], true)
    is { "passed": True, .. },
  )
  assert_true(
    combine_panel_windows(report, report, [], true) is { "passed": False, .. },
  )
  assert_true(
    combine_panel_windows(report, report, ["missing"], true)
    is { "passed": False, .. },
  )
  assert_true(
    combine_panel_windows(
      report,
      panel_test_report(metric, args=["changed"]),
      ["required"],
      true,
    )
    is { "passed": False, .. },
  )
  for
    changed in [
      (
        {
          "complete": true,
          "pairs": 9,
          "passed": true,
          "candidate_median_us": 10.6,
          "upstream_median_us": 10.0,
        } : Json),
      (
        {
          "complete": true,
          "pairs": 9,
          "passed": false,
          "candidate_median_us": 10.0,
          "upstream_median_us": 10.0,
        } : Json),
      (
        {
          "complete": false,
          "pairs": 9,
          "passed": true,
          "candidate_median_us": 10.0,
          "upstream_median_us": 10.0,
        } : Json),
      (
        {
          "complete": true,
          "pairs": 9,
          "passed": true,
          "candidate_median_us": 0.0,
          "upstream_median_us": 10.0,
        } : Json),
    ] {
    let rejected = panel_test_report(changed)
    assert_true(
      combine_panel_windows(rejected, rejected, ["required"], true)
      is { "passed": False, .. },
    )
  }
  let short = panel_test_report(
    probe_summary(
      Array::make(3, { candidate_us: 10.0, upstream_us: 10.0, }),
      3,
      true,
    ),
  )
  assert_true(
    combine_panel_windows(report, short, ["required"], true)
    is { "passed": False, .. },
  )
  let drifted = panel_test_report({
    "complete": true,
    "pairs": 9,
    "passed": true,
    "candidate_median_us": 12.0,
    "upstream_median_us": 10.0,
  })
  assert_true(
    combine_panel_windows(report, drifted, ["required"], false)
    is { "passed": False, .. },
  )
  let rows = real_array(real_field(report, "rows"))
  for
    rejected in [
      real_test_replace(report, "passed", Json(false)),
      real_test_replace(report, "artifact_integrity", Json(false)),
      real_test_replace(report, "probe_pairs", Json(3)),
      real_test_replace(report, "rows", Json([rows[0], rows[0]])),
    ] {
    assert_true(
      combine_panel_windows(rejected, report, ["required"], true)
      is { "passed": False, .. },
    )
  }
}
