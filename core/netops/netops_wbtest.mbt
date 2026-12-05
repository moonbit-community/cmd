///|
test "HTTP method names are case insensitive" {
  for
    (name, expected) in [
      ("GET", Get),
      ("HEAD", Head),
      ("POST", Post),
      ("PUT", Put),
      ("DELETE", Delete),
      ("CONNECT", Connect),
      ("OPTIONS", Options),
      ("TRACE", Trace),
      ("PATCH", Patch),
    ] {
    assert_eq(parse_http_method(name), expected)
    assert_eq(parse_http_method(name.to_lower()), expected)
  }
}

///|
test "body failure context preserves completed write lower bounds and error kinds" {
  let failed = response_body_failure(
    transfer_error(OutputFailure, "failed after a completed prefix", status=200),
    Chunked,
    received_bytes=9L,
    committed_bytes=3L,
  )
  let TransferError(kind~, status~, context~, ..) = failed
  assert_eq(kind, OutputFailure)
  assert_eq(status, Some(200))
  assert_eq(
    context,
    Some(
      failure_context(
        ResponseBody,
        framing=Chunked,
        received_bytes=9L,
        committed_bytes=3L,
        write_outcome_uncertain=true,
      ),
    ),
  )
  let read_failure = response_body_failure(
    transfer_error(PartialBodyFailure, "body ended"),
    FixedLength(12L),
    received_bytes=9L,
    committed_bytes=6L,
  )
  let TransferError(kind~, context~, ..) = read_failure
  assert_eq(kind, PartialBodyFailure)
  assert_eq(
    context,
    Some(
      failure_context(
        ResponseBody,
        framing=FixedLength(12L),
        received_bytes=9L,
        committed_bytes=6L,
      ),
    ),
  )
}

///|
test "RFC 3986 relative references resolve against the current response URL" {
  let base = parse_absolute_url("http://a/b/c/d;p?q")
  let cases = [
    ("g", "http://a/b/c/g"),
    ("./g", "http://a/b/c/g"),
    ("g/", "http://a/b/c/g/"),
    ("/g", "http://a/g"),
    ("//g/x", "http://g/x"),
    ("?y", "http://a/b/c/d;p?y"),
    ("g?y", "http://a/b/c/g?y"),
    ("../g", "http://a/b/g"),
    ("../../g", "http://a/g"),
  ]
  for item in cases {
    assert_eq(resolve_location(base, item.0).to_url(), item.1)
  }
}

///|
test "URL dot removal preserves repeated separators and optionally recognizes encoded dots" {
  for
    (path, expected) in [
      ("/a//b/./../c//", "/a//c//"),
      ("/.././x/..", "/"),
      ("a/../b", "/b"),
      ("../a/./b", "a/b"),
      ("/a/%2E./b/x.%2e/%2e", "/b/x.%2e/"),
      ("/a//%2E%2e/b/%2F", "/a/b/%2F"),
    ] {
    assert_eq(remove_dot_segments(path, encoded_dots=true), expected)
  }
  assert_eq(remove_dot_segments("/a/%2e%2E/b"), "/a/%2e%2E/b")
}

///|
test "unsupported protocols and invalid ports fail before network access" {
  for value in ["ftp://example.test/x", "http://example.test:0/x"] {
    try parse_absolute_url(value) catch {
      TransferError(..) => ()
    } noraise {
      _ => fail("expected URL parsing to fail")
    }
  }
}
