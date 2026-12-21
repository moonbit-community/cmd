///|
test "Basic credentials and cookie sources preserve argument values" {
  let options = parse_options([
    "-u", "user:p:a:ss", "-b", "a=one", "--cookie=jar.txt", "-c", "out.txt", "http://localhost/",
  ])
  assert_eq(options.user, Some("user:p:a:ss"))
  assert_eq(options.cookies, ["a=one", "jar.txt"])
  assert_eq(options.cookie_jar, Some("out.txt"))
}

///|
async test "HTTP options preserve repeated data order and HTTP controls" {
  let data = RequestData::new()
  let headers : Set[Int32] = Set([])
  let options = parse_options(
    configured_arguments(
      [
        "-q", "-sSL", "--max-redirs", "3", "-H", "X-Marker: value", "-X", "PATCH",
        "-d", "a=1", "--data-raw", "b=2", "--retry", "2", "--retry-delay", "0", "--connect-timeout",
        "1.5", "-m", "4", "https://example.test/x",
      ],
      file_headers=headers,
      data~,
    ),
    file_headers=headers,
    data~,
  )
  assert_true(options.global.silent)
  assert_true(options.global.show_error)
  assert_true(options.location)
  assert_eq(options.max_redirects, 3)
  assert_true(options.request_method is Some(@netops.Patch))
  assert_eq(options.headers, [@netops.http_header("X-Marker", "value")])
  guard options.body is @netops.BytesBody(body) else {
    fail("missing request body")
  }
  assert_eq(body, b"a=1&b=2")
  assert_eq(options.retry_count, 2)
  assert_eq(options.retry_delay_ms, 0)
  assert_eq(options.connect_timeout_ms, 1500)
  assert_eq(options.max_time_ms, Some(4000))
  assert_eq(options.urls, ["https://example.test/x"])
}

///|
test "HTTP options reject unsupported and conflicting forms" {
  for
    args in [
      ["-X", "CUSTOM", "https://example.test"],
      ["--max-redirs", "-2", "https://example.test"],
      ["--retry-delay", "0.5", "https://example.test"],
      ["--retry-max-time", "0.5", "https://example.test"],
    ] {
    try parse_options(args) catch {
      UsageError(_) => ()
      e => raise e
    } noraise {
      _ => fail("expected curl usage error")
    }
  }
}

///|
test "max-redirs accepts the upstream unlimited sentinel" {
  let options = parse_options([
    "-L", "--max-redirs", "-1", "https://example.test",
  ])
  assert_eq(options.max_redirects, -1)
}

///|
test "explicit method overrides body inference" {
  let options = parse_options([
    "-X", "put", "-d", "body", "https://example.test",
  ])
  assert_eq(request_method(options, options.body), @netops.Put)
}

///|
test "zero timeout values select their upstream disabled defaults" {
  let options = parse_options([
    "--connect-timeout", "0", "--max-time", "0", "--retry-max-time", "0", "https://example.test",
  ])
  assert_eq(options.connect_timeout_ms, 300_000)
  assert_eq(options.max_time_ms, None)
  assert_eq(options.retry_max_time_ms, None)
  assert_eq(retry_delay(options, 1), 1000)
  assert_eq(retry_delay(options, 2), 2000)
  assert_eq(retry_delay(options, 20), 600_000)
}

///|
test "timeout options reject invalid and out-of-range timers" {
  for
    args in [
      ["--connect-timeout", "-1", "https://example.test"],
      ["--connect-timeout", "nan", "https://example.test"],
      ["--max-time", "inf", "https://example.test"],
      ["--max-time", "2147483.648", "https://example.test"],
      ["--idle-timeout", "0", "https://example.test"],
      ["--idle-timeout", "2147483.648", "https://example.test"],
      ["--retry-max-time", "2147484", "https://example.test"],
    ] {
    try parse_options(args) catch {
      UsageError(_) => ()
      e => raise e
    } noraise {
      _ => fail("expected curl timer usage error")
    }
  }
}

///|
test "progress formatting separates terminal and redirected stderr" {
  assert_eq(progress_text(5L, Some(10L), true, false), "\r50% 5\u{1b}[K")
  assert_eq(progress_text(5L, Some(10L), false, false), "")
  assert_eq(progress_text(10L, Some(10L), false, true), "100% 10\n")
}

///|
test "retry diagnostics preserve show-error without inventing HTTP failures" {
  let options = default_options()
  assert_true(reports_retry_error(options, @netops.PartialBodyFailure))
  options.global.silent = true
  assert_false(reports_retry_error(options, @netops.PartialBodyFailure))
  options.global.show_error = true
  assert_true(reports_retry_error(options, @netops.PartialBodyFailure))
  assert_false(reports_retry_error(options, @netops.HttpStatusFailure))
  options.fail = DropBody
  assert_true(reports_retry_error(options, @netops.HttpStatusFailure))
}

///|
test "fixed-length diagnostics use the structured missing byte count" {
  let context : @netops.TransferFailureContext = {
    phase: @netops.ResponseBody,
    framing: Some(@netops.FixedLength(9L)),
    sent_bytes: 0L,
    received_bytes: 5L,
    committed_bytes: 0L,
    write_outcome_uncertain: true,
  }
  assert_eq(
    error_message(@netops.PartialBodyFailure, "internal detail", Some(context)),
    "end of response with 4 bytes missing",
  )
  assert_eq(
    error_message(@netops.OutputFailure, "write failed", Some(context)),
    "write failed",
  )
  assert_eq(
    error_message(@netops.PartialBodyFailure, "chunk ended", None),
    "chunk ended",
  )
}

///|
test "body failures need all-error retries and keep their transfer exit codes" {
  let options = default_options()
  for
    (kind, code) in [
      (@netops.PartialBodyFailure, 18),
      (@netops.ReceiveFailure, 56),
      (@netops.EmptyReplyFailure, 52),
      (@netops.RewindFailure, 65),
    ] {
    assert_eq(exit_code(kind), code)
    assert_false(can_retry(options, kind, None))
  }
  options.retry_connection_refused = true
  assert_false(can_retry(options, @netops.PartialBodyFailure, None))
  options.retry_all_errors = true
  assert_true(can_retry(options, @netops.PartialBodyFailure, None))
  assert_true(can_retry(options, @netops.ReceiveFailure, None))
  assert_false(can_retry(options, @netops.OutputFailure, None))
}

///|
async test "the URL query limit applies when joining fields and counts the separator" {
  let data = RequestData::new()
  data.append("url-query", b"+" + Bytes::make(99_998, b'x'))
  data.append("url-query", b"")
  guard data.query is Some(query) else { fail("missing query") }
  assert_eq(query.length(), 99_999)
  try data.append("url-query", b"") catch {
    ConfigOptionError("--url-query", "out of memory") => ()
    error => raise error
  } noraise {
    _ => fail("accepted a combined query of 100000 bytes")
  }
  assert_eq(query.length(), 99_999)
}

///|
async test "curl variable expansions reserve one byte for the terminator" {
  let vars = { "x": Bytes::make(MAX_EXPANSION - 1, b'a') }
  let valid = expand_variables("{{x}}", vars, _ => ())
  assert_eq(valid.length(), MAX_EXPANSION - 1)
  for text in ["a{{x}}", "{{x}}z", "{{x:b64}}"] {
    try expand_variables(text, vars, _ => ()) catch {
      VariableTooLarge => ()
      error => raise error
    } noraise {
      _ => fail("oversized expansion accepted")
    }
  }
}

///|
test "curl tool1623 sizes retain binary-unit precision at the signed 64-bit boundary" {
  // Numeric expectations from curl 8.22.0 tests/tunit/tool1623.c.
  for
    (text, bytes) in [
      ("000000000000000000000000000000000010", 10L),
      ("1.001k", 1025L),
      ("1.0001k", 1024L),
      ("22.000001m", 23068673L),
      ("22.0000001m", 23068672L),
      ("5000.99P", 5630614175120894197L),
      ("5000.9999P", 5630625321529969316L),
      ("8191.9999999P", 9223372036735343194L),
      ("9223372036854775807", @int64.MAX_VALUE),
    ] {
    assert_eq(parse_file_size(text), Ok(bytes))
  }
  assert_eq(parse_file_size("8192P"), Err("too large number"))
}

///|
test "URL expansion preserves IPv6 hosts and numbered output captures" {
  let pattern = "http://[::1]/{one,two}/[01-03:2]"
  let expanded = expand_urls(pattern, false)
  assert_eq(expanded.length(), 4)
  assert_eq(expanded[1], ("http://[::1]/one/03", ["one", "03"]))
  assert_eq(expanded[2], ("http://[::1]/two/01", ["two", "01"]))
  assert_eq(expand_urls(pattern, true), [(pattern, [])])
}
