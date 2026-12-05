///|
async test "procps-ng 4.0.4 reports match every column for a fixed meminfo snapshot" {
  let text = @fs.read_text("internal/driver/fixtures/procps-reports.json")
  guard @json.parse(text)
    is { "meminfo": String(snapshot), "reports": Array(reports), .. } else {
    fail("invalid procps report fixture")
  }
  for report in reports {
    guard report
      is { "id": String(id), "args": args, "output": String(output), .. } else {
      fail("invalid procps report")
    }
    let args : Array[String] = @json.from_json(args)
    guard arguments(args, posix=false) is Report(settings) else {
      fail(id + ": expected a report")
    }
    assert_eq(
      @memory.report(snapshot, settings.scale, settings.layout),
      output,
      msg=id,
    )
  }
}

///|
test "fractional intervals accept both decimal separators and round waits up to milliseconds" {
  assert_eq(sample_interval("0.000001"), 1)
  assert_eq(sample_interval("+0,001001"), 2)
  assert_eq(sample_interval(" 2.5"), 2500)
}
