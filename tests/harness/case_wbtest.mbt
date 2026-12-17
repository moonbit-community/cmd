///|
fn sample_case(id : String, command : String) -> Case raise {
  @json.from_json({
    "id": id,
    "command": command,
    "args": [],
    "files": [],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
  })
}

///|
async test "independent case collections preserve frozen bytes and reject overlays" {
  let root = @fs.tmpdir(prefix="mooncmd-independent-cases-")
  defer @fs.rmdir(root, recursive=true)
  let current = {
    ..sample_case("version", "true"),
    expected_stdout_text: Some("true 0.2.0\n"),
  }
  let frozen = {
    ..current,
    expected_stdout_text: Some("true (moonbit cmd) 0.2.0\n"),
  }
  for (name, fixture) in [("current", current), ("frozen", frozen)] {
    @fs.write_file(
      root + "/" + name + ".json",
      ({ "schema": 2, "cases": Json([fixture]) } : Json).stringify(),
    )
    assert_eq(
      load_cases(root + "/" + name + ".json")[0].expected_stdout_text,
      fixture.expected_stdout_text,
    )
  }
  for
    invalid in [
      ({ "schema": 1, "cases": Json([current]) } : Json),
      (
        {
          "schema": 2,
          "case_files": ["current.json"],
          "case_overrides": ["frozen.json"],
        } : Json),
      ({ "schema": 2, "case_files": ["missing.json"] } : Json),
    ] {
    @fs.write_file(root + "/invalid.json", invalid.stringify())
    try load_cases(root + "/invalid.json") catch {
      _ => ()
    } noraise {
      _ => fail("invalid collection accepted")
    }
  }
}

///|
async test "absolute and relative corpus references resolve from the index" {
  let root = @fs.tmpdir(prefix="mooncmd-absolute-corpus")
  defer @fs.rmdir(root, recursive=true)
  @fs.mkdir(root + "/sources")
  @fs.mkdir(root + "/output")
  let source = root + "/sources/current.json"
  let index = root + "/output/cases.json"
  let fixture = sample_case("absolute-reference", "true")
  @fs.write_file(
    source,
    ({ "schema": 2, "cases": Json([fixture]) } : Json).stringify(),
  )
  for reference in [@fs.realpath(source), "../sources/current.json"] {
    @fs.write_file(
      index,
      ({ "schema": 2, "case_files": [reference] } : Json).stringify(),
    )
    let selected = load_cases(index)
    assert_eq(selected.length(), 1)
    assert_eq(selected[0].id, fixture.id)
  }
}

///|
test "declared unordered output preserves duplicates and final newline" {
  assert_true(unordered_lines_equal(b"b\na\na\n", b"a\nb\na\n"))
  assert_false(unordered_lines_equal(b"b\na\n", b"a\nb\na\n"))
  assert_false(unordered_lines_equal(b"b\na", b"a\nb\n"))
  assert_false(unordered_lines_equal(b"\xff\n", b"\xff\n"))
}

///|
test "fixture substitutions preserve binary stdin and enforce every fragment" {
  let fixture = {
    ..sample_case("substitution", "cat"),
    comparison: Some("contract"),
    stdin_text: Some("${WORK}/input"),
    expected_stdout_text: Some("${WORK}/input"),
    expected_stderr_contains_all: Some(["first", "second"]),
    diagnostic_reason: Some("two independent diagnostic details"),
  }
  assert_eq(fixture.input(root="/case"), b"/case/input")
  assert_eq(
    check_contract(
      fixture,
      { status: 0, stdout: b"/case/input", stderr: b"first second", },
      "/case",
    ),
    [],
  )
  assert_false(
    check_contract(
      fixture,
      { status: 0, stdout: b"/case/input", stderr: b"first", },
      "/case",
    ).is_empty(),
  )
  let binary = { ..fixture, stdin_text: None, stdin_hex: Some("00ff"), }
  assert_eq(binary.input(root="/case"), b"\x00\xff")
}

///|
test "HTTP fixture selection follows text stdin and environment expansion" {
  let fixture = sample_case("http-stdin", "curl")
  let base = "http://127.0.0.1:12345"
  let input = { ..fixture, stdin_text: Some("${HTTP_BASE}/one"), }
  assert_true(is_network_case(input))
  assert_eq(
    input.input(root="/case", http_base=base),
    b"http://127.0.0.1:12345/one",
  )
  let environment : Map[String, String] = { "URL": "${HTTP_BASE}/two" }
  assert_true(is_network_case({ ..fixture, environment, }))
  assert_eq(
    expand_environment(environment, "/case", http_base=base)["URL"],
    base + "/two",
  )
  let literal = { ..fixture, stdin_hex: Some("247b485454505f424153457d"), }
  assert_false(is_network_case(literal))
  assert_eq(literal.input(root="/case", http_base=base), b"${HTTP_BASE}")
  let partial = {
    ..input,
    comparison: Some("contract"),
    expected_stdout_text: Some(""),
    expected_stderr_contains: Some("${HTTP_BASE}/one"),
    expected_stderr_contains_all: Some(["${HTTP_BASE}/two"]),
    forbidden_stderr: Some(["${HTTP_BASE}/three"]),
    diagnostic_reason: Some("The temporary port varies by run."),
  }
  let output : RunResult = {
    status: 0,
    stdout: b"",
    stderr: @utf8.encode(base + "/one " + base + "/two"),
  }
  assert_eq(check_contract(partial, output, "/case", http_base=base), [])
  assert_false(
    check_contract(
      { ..partial, forbidden_stderr: Some(["${HTTP_BASE}/one"]), },
      output,
      "/case",
      http_base=base,
    ).is_empty(),
  )
}

///|
async test "file contracts detect changed content absent paths and wrong types" {
  let root = @fs.tmpdir(prefix="mooncmd-effects-test")
  defer (@fs.rmdir(root, recursive=true) catch { _ => () })
  let fixture : Case = @json.from_json({
    "id": "effects",
    "command": "cat",
    "args": [],
    "files": [],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
    "expected_files": [
      {
        "path": "file",
        "kind": "file",
        "content_hex": "00ff",
        "size_bytes": "2",
      },
      { "path": "missing", "exists": false },
    ],
  })
  @fs.write_file(root + "/file", b"\x00\xff")
  assert_eq(check_expected_files(fixture, root), [])
  @fs.write_file(root + "/file", b"changed")
  assert_true(
    check_expected_files(fixture, root).contains("file: content differs"),
  )
  assert_true(
    check_expected_files(fixture, root).contains("file: size differs"),
  )
  @fs.write_file(root + "/missing", b"")
  assert_true(
    check_expected_files(fixture, root).contains("missing: unexpectedly exists"),
  )
  @fs.remove(root + "/file")
  @fs.mkdir(root + "/file")
  assert_true(
    check_expected_files(fixture, root).contains("file: type differs"),
  )
}

///|
test "selection uses union within fields and intersection across fields" {
  let a = sample_case("a", "true")
  let b = sample_case("b", "false")
  let c = sample_case("c", "true")
  assert_eq(
    select_cases([a, b, c], ["true"], ["b", "c"]).map(item => item.id),
    ["c"],
  )
  for
    (commands, ids) in [
      (["missing"], []),
      ([], ["missing"]),
      (["false"], ["a"]),
    ] {
    try select_cases([a, b, c], commands, ids) catch {
      _ => ()
    } noraise {
      _ => fail("invalid or empty selection accepted")
    }
  }
  let aliased = { ..a, aliases: Some(["old-a"]), }
  assert_eq(
    select_cases([aliased, b], [], ["old-a", "a"]).map(item => item.id),
    ["a"],
  )
}

///|
test "unverified metadata and excluded platforms cannot count as covered" {
  let fixture = {
    ..sample_case("metadata", "true"),
    comparison: Some("contract"),
    expected_stdout_text: Some(""),
    expected_stderr_text: Some(""),
    observe: Some(["mode"]),
  }
  assert_true(
    contract_errors(fixture).any(message => {
      message.contains("filesystem expectation")
    }),
  )
  assert_false(
    { ..fixture, host_platforms: Some(["excluded-platform"]), }.platform_applies(),
  )
  let entry : SnapshotEntry = {
    path: "file",
    kind: "file",
    content: b"data",
    metadata: { "mode": "600", "identity": "file" },
  }
  assert_true(snapshots_equal([entry], [entry]))
  assert_false(
    snapshots_equal([entry], [
      { ..entry, metadata: { "mode": "644", "identity": "file" }, },
    ]),
  )
  assert_false(
    snapshots_equal([entry], [
      { ..entry, metadata: { "mode": "600", "identity": "other" }, },
    ]),
  )
  assert_false(snapshots_equal([entry], [{ ..entry, content: b"changed", }]))
}

///|
test "contract requires assertions and distinguishes status 124 from deadline" {
  let empty = { ..sample_case("true", "true"), comparison: Some("contract"), }
  assert_eq(contract_errors(empty).length(), 2)
  let valid = {
    ..empty,
    expected_status: 124,
    expected_stdout_text: Some(""),
    expected_stderr_text: Some(""),
  }
  assert_eq(
    check_contract(valid, { status: 124, stdout: b"", stderr: b"", }, "/tmp"),
    [],
  )
  assert_false(
    check_contract(valid, { status: 0, stdout: b"", stderr: b"", }, "/tmp").is_empty(),
  )
  assert_false(
    check_contract(
      valid,
      { status: 124, stdout: b"wrong", stderr: b"", },
      "/tmp",
    ).is_empty(),
  )
  assert_false(
    check_contract(
      valid,
      { status: 124, stdout: b"", stderr: b"wrong", },
      "/tmp",
    ).is_empty(),
  )
}

///|
test "contract metadata cannot hide a case or assert a vacuous fragment" {
  let valid = {
    ..sample_case("checked", "true"),
    comparison: Some("contract"),
    expected_stdout_text: Some(""),
    expected_stderr_text: Some(""),
  }
  assert_eq(contract_errors(valid), [])
  for comparison in ["", "contrcat", "scenario-typo"] {
    assert_true(
      contract_errors({ ..valid, comparison: Some(comparison), }).any(error => {
        error.contains("unknown comparison")
      }),
    )
  }
  for platforms in [[], ["linx"], ["linux", "linux"]] {
    assert_false(
      contract_errors({ ..valid, host_platforms: Some(platforms), }).is_empty(),
    )
  }
  for platforms in [["linux"], ["macos", "windows"], ["posix"]] {
    assert_eq(contract_errors({ ..valid, host_platforms: Some(platforms), }), [])
  }
  for
    invalid in [
      { ..valid, expected_stdout_contains: Some(""), },
      { ..valid, expected_stderr_contains: Some(""), },
      { ..valid, expected_stdout_contains_all: Some([]), },
      { ..valid, expected_stderr_contains_all: Some(["actual", ""]), },
      { ..valid, forbidden_stderr: Some([""]), },
      { ..valid, expected_rejection: Some("   "), },
      { ..valid, comparison: Some("boundary"), },
    ] {
    assert_false(contract_errors(invalid).is_empty())
    assert_false(
      check_contract(invalid, { status: 0, stdout: b"", stderr: b"", }, "/tmp").is_empty(),
    )
  }
  let vacuous = {
    ..valid,
    expected_status: 1,
    expected_stderr_text: None,
    expected_stderr_contains: Some(""),
    diagnostic_reason: Some(
      "An explanation does not make an empty fragment an assertion.",
    ),
  }
  assert_false(
    check_contract(
      vacuous,
      { status: 1, stdout: b"", stderr: b"unexpected diagnostic", },
      "/tmp",
    ).is_empty(),
  )
  let exact_empty = {
    ..vacuous,
    expected_stderr_contains: None,
    expected_stderr_text: Some(""),
  }
  assert_eq(
    check_contract(
      exact_empty,
      { status: 1, stdout: b"", stderr: b"", },
      "/tmp",
    ),
    [],
  )
  assert_false(
    check_contract(
      exact_empty,
      { status: 1, stdout: b"", stderr: b"unexpected diagnostic", },
      "/tmp",
    ).is_empty(),
  )
}

///|
async test "every workspace case has valid assertion and selection metadata" {
  for path in ["tests/cases/manifest.json", "tests/release/latest-cases.json"] {
    let cases = load_cases(repository_path(path))
    assert_false(cases.is_empty())
    for fixture in cases {
      assert_eq(contract_errors(fixture), [], msg=path + ":" + fixture.id)
    }
  }
}

///|
test "absent file expectations cannot silently discard content or metadata assertions" {
  let fixture = sample_case("absent", "true")
  let absent : ExpectedFile = @json.from_json({
    "path": "absent",
    "exists": false,
  })
  assert_eq(contract_errors({ ..fixture, expected_files: Some([absent]), }), [])
  for
    file in [
      { ..absent, content_hex: Some(""), },
      { ..absent, content_text: Some(""), },
      { ..absent, content_text: Some("unobserved"), },
      { ..absent, kind: Some("file"), },
      { ..absent, mode: Some(384), },
      { ..absent, size_bytes: Some(0L), },
      { ..absent, target: Some("target"), },
      { ..absent, same_identity_as: Some("other"), },
    ] {
    assert_true(
      contract_errors({ ..fixture, expected_files: Some([file]), }).any(error => {
        error.contains("absent file expectation")
      }),
    )
  }
}

///|
async test "absence assertions reject an unexpected empty file after redundant content is removed" {
  let root = @fs.tmpdir(prefix="mooncmd-absence-assertion-")
  defer @fs.rmdir(root, recursive=true)
  let fixture : Case = @json.from_json({
    "id": "absent-file",
    "command": "tee",
    "args": [],
    "files": [],
    "environment": {},
    "normalizations": [],
    "expected_status": 0,
    "comparison": "contract",
    "expected_stdout_text": "",
    "expected_stderr_text": "",
    "expected_files": [{ "path": "later", "exists": false }],
  })
  assert_eq(contract_errors(fixture), [])
  assert_eq(check_expected_files(fixture, root), [])
  @fs.write_file(root + "/later", b"")
  assert_eq(check_expected_files(fixture, root), ["later: unexpectedly exists"])
}

///|
test "binary input and schema one fields remain lossless" {
  let old : Case = @json.from_json({
    "id": "old",
    "command": "cat",
    "args": [],
    "stdin_hex": "00ff",
    "files": [],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
    "delay_ms": 5,
    "timeout_ms": 10,
    "expected_rejection": "unavailable",
  })
  assert_eq(old.input(), b"\x00\xff")
  assert_eq(old.delay_ms, Some(5))
  assert_eq(old.timeout_ms, Some(10))
  assert_eq(old.expected_rejection, Some("unavailable"))
  try input_bytes(Some("61"), Some("a"), "ambiguous") catch {
    _ => ()
  } noraise {
    _ => fail("ambiguous input accepted")
  }
}

///|
test "availability boundary and skip cannot become semantic passes" {
  let report : CaseReport = {
    id: "true",
    command: "true",
    result: "pass",
    verification: "availability",
    stage: "complete",
    detail: "",
    platform: "linux",
    backend: "native",
    source_version: "test",
    duration_ms: 0L,
    observations: [],
    missing_observations: [],
    local_contract: None,
    evidence: None,
  }
  assert_false(report.semantic_pass())
  assert_false({ ..report, verification: "boundary", }.semantic_pass())
  assert_false(
    { ..report, verification: "contract", result: "skip", }.semantic_pass(),
  )
  assert_false(
    { ..report, verification: "differential", missing_observations: ["mode"], }.semantic_pass(),
  )
  assert_true({ ..report, verification: "contract", }.semantic_pass())
}
