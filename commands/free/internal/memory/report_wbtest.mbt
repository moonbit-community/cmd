///|
test "human units use procps ties-to-even and width cutoffs" {
  let scale = Human(decimal=false)
  assert_eq(scale.format(999L), "999Ki")
  assert_eq(scale.format(1000L), "1.0Mi")
  assert_eq(scale.format(1280L), "1.2Mi")
  assert_eq(scale.format(1792L), "1.8Mi")
  assert_eq(scale.format(10239L), "9Mi")
  assert_eq(scale.format(10240L), "10Mi")
}

///|
test "absent high memory and unusable available memory fall back to kernel totals" {
  let layout = Table(wide=false, low_high=true, total=false, committed=false)
  for line in ["", "MemAvailable: 0 kB\n", "MemAvailable: 101 kB\n"] {
    let result = report(
      "MemTotal: 100 kB\nMemFree: 21 kB\n" + line,
      Fixed(divisor=1024L),
      layout,
    )
    assert_true(result.contains("Mem:             100          79          21"))
    assert_true(
      result.contains(
        "Low:             100          79          21\nHigh:              0           0           0\n",
      ),
    )
  }
}

///|
test "wide memory report distinguishes available memory and reclaimable cache" {
  let snapshot = "MemTotal: 100 kB\nMemFree: 25 kB\nMemAvailable: 40 kB\nShmem: 5 kB\nCached: 20 kB\nSReclaimable: 4 kB\nBuffers: 2 kB\nSwapTotal: 10 kB\nSwapFree: 6 kB\n"
  assert_eq(
    report(
      snapshot,
      Fixed(divisor=1024L),
      Table(wide=true, low_high=false, total=true, committed=false),
    ),
    "               total        used        free      shared     buffers       cache   available\nMem:             100          60          25           5           2          24          40\nSwap:             10           4           6\nTotal:           110          64          31\n",
  )
}
