///|
async test "private fixed-time fixtures overlap before serial cases run in order" {
  let fixture : @harness.Case = @json.from_json({
    "id": "fixed-time",
    "command": "test",
    "args": ["new", "-nt", "old"],
    "files": [
      { "path": "old", "content_text": "old", "mtime": "200001010000.00" },
      { "path": "new", "content_text": "new", "mtime": "202001010000.00" },
    ],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
  })
  let cases = Array::makei(4, index => { ..fixture, id: "fixed-time-\{index}", })
  cases.push({ ..fixture, id: "time", observe: Some(["mtime"]), })
  cases.push({ ..fixture, id: "delay", delay_ms: Some(1), })
  cases.push({ ..fixture, id: "network", args: ["${HTTP_BASE}"], })
  for jobs in [1, 2, 4] {
    let active = Ref(0)
    let peak = Ref(0)
    let completed : Array[String] = []
    run_scheduled_tasks(cases, jobs, item => {
      if !item.id.has_prefix("fixed-time-") {
        assert_true(completed.length() >= 4)
        assert_eq(active.val, 0)
      }
      active.val += 1
      peak.val = peak.val.max(active.val)
      @async.sleep(1)
      active.val -= 1
      completed.push(item.id)
    })
    assert_eq(peak.val, jobs)
    assert_eq(active.val, 0)
    assert_eq(completed[4:].to_owned(), ["time", "delay", "network"])
  }
}
