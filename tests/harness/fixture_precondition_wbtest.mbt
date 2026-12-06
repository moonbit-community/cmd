///|
fn readability_fixture(readable : Bool) -> Case raise {
  @json.from_json({
    "id": "readability-precondition",
    "command": "find",
    "args": [],
    "files": [
      { "path": "input", "content_text": "visible", "readable": readable },
    ],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
  })
}

///|
async test "fixture readability prerequisites are checked before execution" {
  let root = @fs.tmpdir(prefix="mooncmd-readable-precondition")
  defer (@fs.rmdir(root, recursive=true) catch { _ => () })
  prepare_fixture(root, readability_fixture(true))
  let detail = try {
    prepare_fixture(root, readability_fixture(false))
    "incorrectly accepted"
  } catch {
    error => error.to_string()
  }
  assert_true(detail.contains("fixture precondition:"))
  assert_true(detail.contains("input: readable=false, observed=true"))
}

///|
async test "failed readability prerequisites remain fixture infrastructure failures" {
  let root = @fs.tmpdir(prefix="mooncmd-readable-report")
  defer (@fs.rmdir(root, recursive=true) catch { _ => () })
  let fixture = {
    ..readability_fixture(false),
    comparison: Some("contract"),
    expected_stdout_text: Some(""),
    expected_stderr_text: Some(""),
  }
  let report = execute_contract(
    fixture,
    root + "/missing-artifact",
    root + "/reports",
  )
  assert_eq(report.result, "infra")
  assert_eq(report.stage, "fixture")
  assert_true(report.detail.contains("fixture precondition:"))
  assert_false(report.semantic_pass())
}

///|
async test "implicit directory declarations preserve creation modes and reject mode overrides" {
  let root = @fs.tmpdir(prefix="mooncmd-parent-declaration-")
  defer @async.protect_from_cancel(() => @fs.rmdir(root, recursive=true))
  let fixture : Case = @json.from_json({
    "id": "parent-declaration",
    "command": "find",
    "args": [],
    "files": [
      { "path": "parent/child", "content_text": "retained" },
      { "path": "parent", "kind": "directory" },
    ],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
  })
  prepare_fixture(root, fixture)
  assert_true(@fs.kind(root + "/parent", follow_symlink=false) is Directory)
  assert_eq(@fs.read_file(root + "/parent/child").text(), "retained")
  let overridden = {
    ..fixture,
    files: [{ ..fixture.files[1], mode: Some(0o777), }],
  }
  let detail = try {
    prepare_fixture(root, overridden)
    "incorrectly accepted"
  } catch {
    error => error.to_string()
  }
  assert_true(detail.contains("cannot override its creation mode"))
  assert_eq(@fs.read_file(root + "/parent/child").text(), "retained")
}

///|
// async/fs reports Windows FILETIME seconds and POSIX Unix seconds.
let fixture_unix_epoch : Int64 = if @async.platform is Windows {
  11644473600L
} else {
  0L
}

///|
async test "paired fixture trees retain independent bytes, root templates and timestamp order" {
  let root = @fs.tmpdir(prefix="mooncmd-paired-fixtures-")
  defer @fs.rmdir(root, recursive=true)
  let a = root + "/candidate"
  let b = root + "/oracle"
  let fixture : Case = @json.from_json({
    "id": "paired",
    "command": "cat",
    "args": [],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
    "files": [
      {
        "path": "parent/金 [a]'.bin",
        "content_hex": "00Ff",
        "atime": "200001010000.00",
        "mtime": "200001010000.00",
      },
      { "path": "parent", "kind": "directory", "mtime": "200101010000.00" },
      { "path": "here", "content_text": "${WORK}\n${HTTP_BASE}" },
      { "path": "url", "content_hex": "247b485454505f424153457d" },
    ],
  })
  let requests = []
  with_fixture_timestamps([fixture], set_times => {
    prepare_fixture(a, fixture, reference_root=b, http_base="http://local", set_times=(
      paths,
      atime,
      mtime,
    ) => {
      requests.push(paths.length())
      set_times(paths, atime, mtime)
    })
  })
  assert_eq(requests, [2, 2])
  for work in [a, b] {
    let data = work + "/parent/金 [a]'.bin"
    assert_eq(@fs.atime(data).0, fixture_unix_epoch + 946684800L)
    assert_eq(@fs.mtime(data).0, fixture_unix_epoch + 946684800L)
    assert_eq(@fs.mtime(work + "/parent").0, fixture_unix_epoch + 978307200L)
    assert_eq(@fs.read_file(data).binary(), b"\x00\xff")
    assert_eq(@fs.read_file(work + "/here").text(), work + "\nhttp://local")
    assert_eq(@fs.read_file(work + "/url").text(), "http://local")
  }
  @fs.write_file(a + "/parent/金 [a]'.bin", "changed")
  assert_eq(@fs.read_file(b + "/parent/金 [a]'.bin").binary(), b"\x00\xff")
}

///|
async test "concurrent timestamp requests retain their own responses after an invalid date" {
  let root = @fs.tmpdir(prefix="mooncmd-time-requests-")
  defer @fs.rmdir(root, recursive=true)
  let file : FixtureFile = @json.from_json({
    "path": "first",
    "mtime": "200001010000.00",
  })
  let fixture = { ..readability_fixture(true), files: [file], }
  @fs.write_file(root + "/first", "")
  @fs.write_file(root + "/second", "")
  with_fixture_timestamps([fixture], set_times => {
    try set_times([root + "/first"], None, Some("invalid")) catch {
      error =>
        assert_true(
          error.to_string().contains("fixed timestamp fixture failed"),
        )
    } noraise {
      _ => fail("invalid timestamp passed")
    }
    ignore(
      @async.all([
        () => set_times([root + "/first"], Some("199901010000.00"), file.mtime),
        () => set_times([root + "/second"], None, Some("200101010000.00")),
      ]),
    )
  })
  assert_eq(@fs.atime(root + "/first").0, fixture_unix_epoch + 915148800L)
  assert_eq(@fs.mtime(root + "/first").0, fixture_unix_epoch + 946684800L)
  assert_eq(@fs.mtime(root + "/second").0, fixture_unix_epoch + 978307200L)
}

///|
test "binary fixture decoding retains the original error offsets" {
  for
    (input, problem) in [
      ("0f0", "odd hex length"),
      ("01fZ", "invalid hex at offset 2"),
      ("ff金A", "invalid hex at offset 2"),
    ] {
    try decode_hex(input, "fixture") catch {
      error => assert_true(error.to_string().contains("fixture: " + problem))
    } noraise {
      _ => fail("invalid bytes passed")
    }
  }
}
