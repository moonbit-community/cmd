///|
async test "compressed input flags enable and disable the gzip reader" {
  for
    (flags, enabled) in [
      (["-z"], true),
      (["--search-zip"], true),
      (["-zz", "--no-search-zip"], false),
    ] {
    let low = LowArgs::default()
    parse_into([..flags, "alpha", "-"], low)
    assert_eq(ExecutionPlan::from_low_args(low).input.search_zip, enabled)
  }
}
