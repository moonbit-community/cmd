///|
test "grep execution keeps summaries separate from line output and contextual span output" {
  let base = streaming_options()
  assert_true(base.execution(false) is BatchedRecords)
  assert_true(base.execution(true) is Records)
  for output in [Count, Quiet, MatchingFiles, NonmatchingFiles] {
    assert_true(
      { ..base, output, only_matching: true, }.execution(false) is Summary,
    )
  }
  assert_true({ ..base, only_matching: true, }.execution(false) is MatchSpans)
  assert_true(
    { ..base, only_matching: true, context_enabled: true, }.execution(false)
    is Records,
  )
  assert_true(
    { ..base, only_matching: true, invert: true, }.execution(false) is Records,
  )
  assert_true({ ..base, line_number: true, }.execution(false) is Records)
}
