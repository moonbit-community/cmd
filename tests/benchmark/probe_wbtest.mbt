///|
test "diagnostic probes cannot qualify incomplete noisy or invalid samples" {
  assert_true(measurement("probe", Map([])) is Probe(9, 0))
  assert_true(
    measurement("probe", Map([("--window", "1"), ("--probe-pairs", "3")]))
    is Probe(3, 1),
  )
  for
    (mode, key, value) in [
      ("baseline", "--probe-pairs", "9"),
      ("run", "--window", "0"),
      ("probe", "--window", "2"),
      ("probe", "--probe-pairs", "0"),
      ("probe", "--probe-pairs", "2"),
      ("probe", "--probe-pairs", "4"),
      ("probe", "--probe-pairs", "107"),
      ("probe", "--probe-pairs", "not-a-number"),
    ] {
    try measurement(mode, Map([(key, value)])) catch {
      _ => ()
    } noraise {
      _ => fail("invalid sampling options accepted")
    }
  }
  let samples : Array[PairedSample] = Array::make(9, {
    candidate_us: 20.0,
    upstream_us: 10.0,
  })
  assert_true(
    probe_summary(samples, 9, true)
    is { "passed": True, "ratio": Number(2.0, ..), .. },
  )
  for
    result in [
      probe_summary([], 9, true),
      probe_summary(samples, 11, true),
      probe_summary(samples, 9, false),
      probe_summary(
        samples.map(pair => { ..pair, candidate_us: 0.0, }),
        9,
        true,
      ),
      probe_summary(
        Array::makei(9, i => {
          candidate_us: 20.0,
          upstream_us: [1.0, 10.0, 100.0][i % 3],
        }),
        9,
        true,
      ),
    ] {
    assert_true(result is { "passed": False, .. })
  }
}
