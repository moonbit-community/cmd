///|
async fn run_tail_follow_process(
  program : String,
  prefix : Array[String],
  files : Array[(Bytes, Bytes)],
  ready~ : Bytes,
  truncate? : Bytes,
  failures~ : Array[String],
) -> (Bytes, Bytes) {
  let root = @fs.tmpdir(prefix="mooncmd-tail-follow")
  defer cleanup_compat_fixture(root)
  let paths = []
  for index, (initial, _) in files {
    let path = root_path(root, "log-\{index}")
    paths.push(path)
    @fs.write_file(path, initial)
  }
  let stdout = root_path(root, "stdout")
  let stderr = root_path(root, "stderr")
  @async.with_task_group(group => {
    let child = @harness.spawn(
      group,
      program,
      [..prefix, ..paths],
      stdout=@process.redirect_to_file(stdout),
      stderr=@process.redirect_to_file(stderr),
      cancel_handler=@process.hard_cancel(),
      no_wait=true,
    )
    // Observe each write before the next one can truncate it or change the
    // order of updates to different files.
    async fn observed(marker : Bytes) -> Bool {
      let deadline = @async.now() + 5000L
      while @async.now() < deadline {
        if @fs.read_file(stdout).binary().find(marker) is Some(_) {
          return true
        }
        if child.try_wait() is Some(_) {
          break
        }
        @async.sleep(10)
      }
      failures.push("tail: did not observe " + marker.to_string())
      false
    }
    guard observed(ready) else { return }
    for index, (_, append) in files {
      if append.is_empty() {
        continue
      }
      @fs.write_file(
        paths[index],
        append,
        append=true,
        create_mode=OpenExisting,
      )
      guard observed(append) else { return }
    }
    if truncate is Some(data) {
      @fs.write_file(paths[0], data)
      guard observed(data) else { return }
    }
    record_result(
      cancel_pending_child(child, "tail follow"),
      "tail: follow ended before cancellation",
      failures,
    )
  })
  (@fs.read_file(stdout).binary(), @fs.read_file(stderr).binary())
}

///|
fn record_tail_follow_result(
  result : (Bytes, Bytes),
  expected_stdout : Bytes,
  label : String,
  failures : Array[String],
) -> Unit {
  if !@harness.bytes_equal(result.0, expected_stdout) {
    failures.push(
      "tail: \{label} stdout mismatch; expected \{expected_stdout}, got \{result.0}",
    )
  }
  if result.1.length() != 0 {
    failures.push("tail: \{label} wrote unexpected stderr: \{result.1}")
  }
}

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
    [(b"one\ntwo\nthree\n", b"four\n")],
    ready=b"three\n",
    failures~,
  )
  record_tail_follow_result(
    append_lines, b"two\nthree\nfour\n", "line append", failures,
  )
  let append_bytes = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-s", "0.02", "-c", "2"],
    [(b"abcdef", b"gh")],
    ready=b"ef",
    failures~,
  )
  record_tail_follow_result(append_bytes, b"efgh", "byte append", failures)
  let no_newline = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-s", "0.02", "-n", "1"],
    [(b"left", b"-right\n")],
    ready=b"left",
    failures~,
  )
  record_tail_follow_result(no_newline, b"left-right\n", "no newline", failures)
  let truncated = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-s", "0.02"],
    [(b"before\n", b"append\n")],
    ready=b"before\n",
    truncate=b"reset\n",
    failures~,
  )
  if truncated.0 != b"before\nappend\nreset\n" ||
    !@harness.contains_bytes(truncated.1, "log-0") ||
    !@harness.contains_bytes(truncated.1, ": file truncated\n") {
    failures.push(
      "tail: unexpected truncation result stdout=\{truncated.0} stderr=\{truncated.1}",
    )
  }
  let multiple = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-s", "0.02", "-q", "-n", "1"],
    [(b"first\n", b"first-add\n"), (b"second\n", b"second-add\n")],
    ready=b"second\n",
    failures~,
  )
  record_tail_follow_result(
    multiple, b"first\nsecond\nfirst-add\nsecond-add\n", "multiple files", failures,
  )
  let with_headers = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-s", "0.02", "-v", "-n", "1"],
    [(b"header-one\n", b""), (b"header-two\n", b"")],
    ready=b"header-two\n",
    failures~,
  )
  if !@harness.contains_bytes(with_headers.0, "==> ") ||
    !@harness.contains_bytes(with_headers.0, "header-one") ||
    !@harness.contains_bytes(with_headers.0, "header-two") {
    failures.push("tail: verbose follow headers missing: \{with_headers.0}")
  }
  let default_interval = run_tail_follow_process(
    tail,
    [..prefix, "-f", "-q", "-n", "1"],
    [(b"ready\n", b"default\n")],
    ready=b"ready\n",
    failures~,
  )
  record_tail_follow_result(
    default_interval, b"ready\ndefault\n", "default interval", failures,
  )
}
