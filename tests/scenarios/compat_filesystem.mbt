///|
async fn run_tail_follow_cases(
  bin_root : String,
  failures : Array[String],
) -> Unit {
  let tail = @harness.command_program()
  let prefix = @harness.command_args(bin_root, "tail", [])
  let append_lines = run_tail_follow_process(
    tail,
    [..prefix, "--follow", "--sleep-interval", "0.02", "-n", "2"],
    [b"one\ntwo\nthree\n"],
    [b"four\n"],
    [None],
    ready_marker="three\n",
  )
  record_tail_follow_result(
    append_lines, b"two\nthree\nfour\n", "line append", failures,
  )
  let append_bytes = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-s", "0.02", "-c", "2"],
    [b"abcdef"],
    [b"gh"],
    [None],
    ready_marker="ef",
  )
  record_tail_follow_result(append_bytes, b"efgh", "byte append", failures)
  let no_newline = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-s", "0.02", "-n", "1"],
    [b"left"],
    [b"-right\n"],
    [None],
    ready_marker="left",
  )
  record_tail_follow_result(no_newline, b"left-right\n", "no newline", failures)
  let truncated = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-s", "0.02"],
    [b"before\n"],
    [b"append\n"],
    [Some(b"reset\n")],
    ready_marker="before\n",
  )
  if truncated.0 != b"before\nappend\nreset\n" ||
    !@harness.contains_bytes(truncated.1, "log-0") ||
    !@harness.contains_bytes(truncated.1, ": file truncated\n") {
    compat_fail(
      "tail: unexpected truncation result stdout=\{truncated.0} stderr=\{truncated.1}",
      failures,
    )
  }
  let multiple = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-s", "0.02", "-q", "-n", "1"],
    [b"first\n", b"second\n"],
    [b"first-add\n", b"second-add\n"],
    [None, None],
    ready_marker="second\n",
  )
  record_tail_follow_result(
    multiple, b"first\nsecond\nfirst-add\nsecond-add\n", "multiple files", failures,
  )
  let with_headers = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-s", "0.02", "-v", "-n", "1"],
    [b"header-one\n", b"header-two\n"],
    [b"", b""],
    [None, None],
    ready_marker="header-two\n",
  )
  if !@harness.contains_bytes(with_headers.0, "==> ") ||
    !@harness.contains_bytes(with_headers.0, "header-one") ||
    !@harness.contains_bytes(with_headers.0, "header-two") {
    compat_fail(
      "tail: verbose follow headers missing: \{with_headers.0}",
      failures,
    )
  }
  let default_interval = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-q", "-n", "1"],
    [b"ready\n"],
    [b"default\n"],
    [None],
    ready_marker="ready\n",
    poll_wait_ms=1800,
  )
  record_tail_follow_result(
    default_interval, b"ready\ndefault\n", "default interval", failures,
  )
}
