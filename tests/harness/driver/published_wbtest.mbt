///|
async test "published manifests resolve aliases once and keep frozen expectations separate" {
  let root = @fs.tmpdir(prefix="release-selection-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/selection.json"
  let current = root + "/current.json"
  let frozen : Json = {
    "id": "cat-case",
    "aliases": ["old-cat"],
    "command": "cat",
    "args": [],
    "files": [],
    "environment": {},
    "normalizations": [],
    "expected_status": 0,
    "comparison": "contract",
  }
  @fs.write_text(
    root + "/frozen.json",
    ({ "schema": 2, "cases": [frozen] } : Json).stringify(),
  )
  let eligible = { "cat": true }
  let select = async fn(ids : Array[String]) {
    let manifest : Json = {
      "schema": 2,
      "candidate": false,
      "base_manifest": "frozen.json",
      "commands": [
        { "name": "cat", "version": "0.0.1", "package_name": "old/cat" },
      ],
      "case_ids": ids,
      "extra_cases": [],
    }
    @fs.write_text(path, manifest.stringify())
    load_published_cases(path, current, eligible)
  }
  let cases = select(["old-cat"])
  assert_eq(cases.map(item => item.id), ["cat-case"])
  for ids in [["cat-case", "cat-case"], ["old-cat", "cat-case"], ["unknown"]] {
    try select(ids) catch {
      _ => ()
    } noraise {
      _ => fail("duplicate or missing expectation accepted")
    }
  }
  eligible["cat"] = false
  try select(["cat-case"]) catch {
    _ => ()
  } noraise {
    _ => fail("nonreleasable primary command accepted")
  }
}

///|
test "only a schema 2 candidate can refer to the workspace corpus" {
  let selection : PublishedSelection = {
    schema: 2,
    candidate: Some(true),
    base_manifest: "../cases/manifest.json",
    case_ids: ["cat-case"],
    extra_cases: [],
  }
  assert_eq(
    selection.expectation_path("elsewhere/candidate.json", "current.json"),
    "current.json",
  )
  for
    invalid in [
      { ..selection, schema: 1, },
      { ..selection, case_ids: [], },
      { ..selection, case_ids: [""], },
      { ..selection, candidate: Some(false), },
      { ..selection, candidate: None, },
      { ..selection, base_manifest: "../../cases/manifest.json", },
      { ..selection, extra_cases: [{}], },
    ] {
    try invalid.expectation_path("candidate.json", "current.json") catch {
      _ => ()
    } noraise {
      _ => fail("invalid published selection accepted")
    }
  }
}

///|
async test "a subset reads each selected or related module once and skips local-only children" {
  let fixture : @harness.Case = @json.from_json({
    "id": "cat-case",
    "command": "cat",
    "related_commands": ["sort", "cat", "timeout"],
    "args": [],
    "files": [],
    "environment": {},
    "normalizations": [],
    "expected_status": 0,
  })
  let eligible = { "cat": true, "sort": true, "timeout": false }
  let reads : Array[String] = []
  let coordinates = published_coordinates([fixture, fixture], eligible, read_version=name => {
    reads.push(name)
    if name == "cat" {
      "0.2.9"
    } else {
      "0.1.2"
    }
  })
  reads.sort()
  assert_eq(reads, ["cat", "sort"])
  assert_eq(coordinates["cat"], "cli/cat@0.2.9")
  assert_eq(coordinates["sort"], "cli/sort@0.1.2")
  try
    published_coordinates(
      [{ ..fixture, related_commands: Some(["unknown"]), }],
      eligible,
      read_version=_ => "1.0.0",
    )
  catch {
    _ => ()
  } noraise {
    _ => fail("unknown child accepted")
  }
}

///|
async test "startup stops at the first unavailable coordinate without falling back" {
  let coordinates = { "cat": "cli/cat@0.2.9", "sort": "cli/sort@0.1.2" }
  @harness.configure_commands(coordinates, "moonx")
  defer @harness.configure_commands(Map([]), "moonrun")
  let calls : Array[Array[String]] = []
  let reports : Array[@harness.CaseReport] = []
  let ready = prime_published_commands(
    coordinates,
    reports,
    wasm_retries=1,
    pause=() => (),
    execute=(program, args, _) => {
      assert_eq(program, "moonx")
      calls.push(args)
      {
        output: {
          status: 1,
          stdout: b"",
          stderr: b"package version not found",
        },
        timed_out: false,
        cleanup_error: None,
      }
    },
  )
  assert_false(ready)
  assert_eq(calls, [["cli/cat@0.2.9", "--", "--version"]])
  assert_eq(reports.length(), 1)
  assert_eq(reports[0].result, "fail")
  assert_eq(reports[0].source_version, "0.2.9")
  assert_true(reports[0].detail.contains("package version not found"))
}

///|
async test "only missing MoonX assets retry within a shared release budget" {
  let coordinates = { "cat": "cli/cat@0.2.9", "sort": "cli/sort@0.1.2" }
  @harness.configure_commands(coordinates, "moonx")
  defer @harness.configure_commands(Map([]), "moonrun")
  let missing : @harness.TimedRun = {
    output: {
      status: 1,
      stdout: b"",
      stderr: b"Error: Prebuilt wasm asset does not exist\r\n",
    },
    timed_out: false,
    cleanup_error: None,
  }
  fn download_error(asset : String, cause : String) -> @harness.TimedRun {
    let stderr = @utf8.encode(
      "Error: failed to download `\{asset}` for `cli/cat@0.2.9`\r\n\r\nCaused by:\r\n    registry returned HTTP \{cause}\r\n",
    )
    { ..missing, output: { ..missing.output, status: 255, stderr, }, }
  }
  let calls = []
  let reports = []
  let ready = prime_published_commands(
    coordinates,
    reports,
    wasm_retries=3,
    pause=() => (),
    execute=(_, args, _) => {
      calls.push(args[0])
      match calls.length() {
        1 => download_error("cat.wasm.sha256", "404 (Not Found)")
        2 => download_error("cat.wasm", "404 (Not Found)")
        3 =>
          {
            ..missing,
            output: { status: 0, stdout: b"cat 0.2.9\n", stderr: b"", },
          }
        _ => missing
      }
    },
  )
  assert_false(ready)
  assert_eq(calls, [
    "cli/cat@0.2.9", "cli/cat@0.2.9", "cli/cat@0.2.9", "cli/sort@0.1.2", "cli/sort@0.1.2",
  ])
  assert_eq(reports.map(r => r.result), ["pass", "fail"])
  assert_true(reports[1].detail.contains("Prebuilt wasm asset does not exist"))
  for
    (response, retries) in [
      (missing, 0),
      (download_error("cat.wasm.sha256", "403 (Forbidden)"), 1),
      (download_error("other.wasm", "404 (Not Found)"), 1),
      ({ ..missing, timed_out: true, }, 1),
      ({ ..missing, cleanup_error: Some("cleanup"), }, 1),
      (
        {
          ..missing,
          output: { ..missing.output, stderr: b"checksum mismatch", },
        },
        1,
      ),
    ] {
    calls.clear()
    assert_false(
      prime_published_commands(
        coordinates,
        [],
        wasm_retries=retries,
        pause=() => (),
        execute=(_, args, _) => {
          calls.push(args[0])
          response
        },
      ),
    )
    assert_eq(calls, ["cli/cat@0.2.9"])
  }
}

///|
async test "only a clean version probe with exact output permits acceptance" {
  let coordinates = { "cat": "cli/cat@0.2.2" }
  @harness.configure_commands(coordinates, "moonx")
  defer @harness.configure_commands(Map([]), "moonrun")
  let ok : @harness.TimedRun = {
    output: { status: 0, stdout: b"cat 0.2.2\n", stderr: b"", },
    timed_out: false,
    cleanup_error: None,
  }
  for
    (run, expected) in [
      (ok, "pass"),
      ({ ..ok, output: { ..ok.output, stdout: b"cat 0.2.1\n", }, }, "fail"),
      ({ ..ok, output: { ..ok.output, stderr: b"warning", }, }, "fail"),
      ({ ..ok, timed_out: true, }, "fail"),
      ({ ..ok, cleanup_error: Some("cleanup"), }, "infra"),
    ] {
    let reports : Array[@harness.CaseReport] = []
    let ready = prime_published_commands(coordinates, reports, execute=(_, _, _) =>
      run)
    assert_eq(ready, expected == "pass")
    assert_eq(reports.length(), 1)
    assert_eq(reports[0].result, expected)
    if !ready {
      assert_true(reports[0].detail.contains("cli/cat@0.2.2"))
    }
  }
}
