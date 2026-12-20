///|
#derive(ToJson)
priv struct ScenarioTimestampObservation {
  before_atime : String
  after_atime : String
  before_mtime : String
  after_mtime : String
}

///|
// Keep the seconds/nanoseconds pair used by fixture JSON and host comparisons.
fn observed_time(value : @fs.Timestamp) -> (Int64, Int32) {
  (value.sec(), value.subsec_nanos())
}

///|
fn scenario_timestamp_text(value : (Int64, Int32)) -> String {
  let (seconds, nanos) = value
  "\{seconds}:\{nanos}"
}

///|
async fn diff_directory_devices_boundary_scenario(
  root : String,
  work : String,
) -> Unit {
  let left = work + "/left"
  let right = work + "/right"
  @fs.mkdir(left)
  @fs.mkdir(right)
  @fs.symlink(left + "/device", target="/dev/null")
  defer @fs.remove(left + "/device")
  @fs.symlink(right + "/device", target="/dev/zero")
  defer @fs.remove(right + "/device")
  assert_eq(@fs.kind(left + "/device"), CharDevice)
  assert_eq(@fs.kind(right + "/device"), CharDevice)
  let result = scenario_run(work, root, "diff", ["-r", left, right], stdin=b"")
  assert_eq(result.status, 2)
  assert_eq(result.stdout, b"")
  assert_eq(
    result.stderr,
    b"diff: unsupported capability: directory device-number comparison\n",
  )
  let left_kind = @fs.kind(left + "/device", follow_symlink=false)
  let right_kind = @fs.kind(right + "/device", follow_symlink=false)
  let left_target = @fs.realpath(left + "/device")
  let right_target = @fs.realpath(right + "/device")
  let observed : Json = {
    "left": {
      "kind": Json(if left_kind == SymLink { "symlink" } else { "other" }),
      "resolved_target": Json(left_target),
    },
    "right": {
      "kind": Json(if right_kind == SymLink { "symlink" } else { "other" }),
      "resolved_target": Json(right_target),
    },
  }
  @fs.write_text(
    work + "/device-observations.json",
    observed.stringify(indent=2) + "\n",
  )
  assert_eq(left_kind, SymLink)
  assert_eq(right_kind, SymLink)
  assert_eq(left_target, "/dev/null")
  assert_eq(right_target, "/dev/zero")
}

///|
async fn rejected_touch_timestamp_scenario(
  root : String,
  work : String,
) -> Unit {
  // Repository paths can be read by unrelated indexing or synchronization
  // services. Keep the sensitive observation interval in a private fixture.
  let isolated = @fs.tmpdir(prefix="mooncmd-touch-timestamps-")
  defer (@fs.remove(isolated, recursive=true) catch {
    error => raise @harness.ScenarioCleanup(error.to_string())
  })
  let source = isolated + "/source"
  @fs.write_text(source, "preserve source", permission=0o640)
  {
    let file = @fs.open(source, mode=ReadOnly)
    defer file.close()
    assert_eq(file.text.read_all(), "preserve source")
    file.sync(only_data=false)
  }
  let atime = observed_time(@fs.atime(source))
  let mtime = observed_time(@fs.mtime(source))
  let touched = scenario_run(work, root, "touch", [source], stdin=b"")
  let observed_atime = observed_time(@fs.atime(source))
  let observed_mtime = observed_time(@fs.mtime(source))
  // Capture both timestamps before reading bytes or copying any evidence.
  // These exact values survive assertion failures; cross-volume rename is not
  // involved in retaining the isolated file.
  let captured : ScenarioTimestampObservation = {
    before_atime: scenario_timestamp_text(atime),
    after_atime: scenario_timestamp_text(observed_atime),
    before_mtime: scenario_timestamp_text(mtime),
    after_mtime: scenario_timestamp_text(observed_mtime),
  }
  @fs.write_text(work + "/../filesystem-origin.txt", isolated)
  @fs.write_text(
    work + "/../timestamp-observations.json",
    @harness.canonical_json(ToJson::to_json(captured)),
  )
  let content = @fs.read_binary(source)
  @fs.write_binary(work + "/timestamp-source", content)
  assert_true(touched.status != 0)
  assert_eq(observed_atime, atime)
  assert_eq(observed_mtime, mtime)
  assert_eq(content, b"preserve source")
}

///|
async fn filesystem_fidelity_scenario(root : String, work : String) -> Unit {
  let source = work + "/source"
  let destination = work + "/destination"
  @fs.write_text(source, "preserve source", permission=0o640)
  @fs.write_text(destination, "preserve destination")
  let linked = @harness.run("ln", [source, work + "/alias"])
  assert_eq(linked.status, 0)
  let identity_args = if @async.platform is MacOS {
    ["-f", "%i:%l"]
  } else {
    ["-c", "%i:%h"]
  }
  let identities_before = @harness.run(
    "stat",
    [..identity_args, source, work + "/alias"],
    stdin=b"",
  )
  assert_eq(identities_before.status, 0)
  let before = @harness.snapshot(work, observe=["identity", "mode", "mtime"])
  for
    args in [
      [source, source],
      [source, destination],
      [source, work + "/alias"],
      ["--no-preserve=mode", source, work + "/alias"],
    ] {
    let result = scenario_run(work, root, "cp", args, stdin=b"")
    assert_true(result.status != 0)
    assert_eq(result.stdout, b"")
    assert_true(@harness.contains_bytes(result.stderr, "cp:"))
    assert_true(
      @harness.snapshots_equal(
        before,
        @harness.snapshot(work, observe=["identity", "mode", "mtime"]),
      ),
    )
  }
  // Raw identities are compared only before/after within this same fixture.
  let identities_after = @harness.run(
    "stat",
    [..identity_args, source, work + "/alias"],
    stdin=b"",
  )
  assert_eq(identities_after.status, 0)
  assert_eq(identities_after.stdout, identities_before.stdout)
  let copied = scenario_run(
    work,
    root,
    "cp",
    ["--no-preserve=mode", source, work + "/new"],
    stdin=b"",
  )
  assert_eq(copied.status, 0)
  assert_eq(copied.stdout, b"")
  assert_eq(copied.stderr, b"")
  assert_eq(@fs.read_text(work + "/new"), "preserve source")

  @harness.assert_observation(
    "cp/new-copy",
    "cp",
    {
      "status": copied.status,
      "stdout": @harness.scenario_text(copied.stdout),
      "stderr": @harness.scenario_text(copied.stderr),
      "content": @fs.read_text(work + "/new"),
    },
    { "status": 0, "stdout": "", "stderr": "", "content": "preserve source" },
  )

  @fs.write_text(work + "/mode-reference", "", permission=0o666)
  let snapshot = @harness.snapshot(work, observe=["mode"])

  @harness.assert_mode_pair(
    "cp/new-mode",
    "cp",
    snapshot.iter().find_first(item => item.path == "new").unwrap().metadata["mode"],
    snapshot.iter().find_first(item => item.path == "mode-reference").unwrap().metadata["mode"],
  )

  assert_eq(
    snapshot.iter().find_first(item => item.path == "new").unwrap().metadata["mode"],
    snapshot.iter().find_first(item => item.path == "mode-reference").unwrap().metadata["mode"],
  )
  rejected_touch_timestamp_scenario(root, work)
  let mtime = observed_time(@fs.mtime(source))
  assert_eq(@fs.read_text(source), "preserve source")
  let absent = scenario_run(
    work,
    root,
    "touch",
    ["-c", work + "/absent"],
    stdin=b"",
  )
  assert_eq(absent.status, 0)
  assert_eq(absent.stdout, b"")
  assert_false(@fs.exists(work + "/absent"))
  let created = scenario_run(
    work,
    root,
    "touch",
    [work + "/created"],
    stdin=b"",
  )
  assert_eq(created.status, 0)
  assert_eq(created.stdout, b"")
  assert_true(@fs.exists(work + "/created"))
  let partial = scenario_run(
    work,
    root,
    "touch",
    [work + "/earlier-created", source],
    stdin=b"",
  )
  assert_true(partial.status != 0)
  assert_true(@fs.exists(work + "/earlier-created"))
  assert_eq(observed_time(@fs.mtime(source)), mtime)
  let made = scenario_run(
    work,
    root,
    "mkdir",
    ["-p", "-m700", work + "/parent/leaf"],
    stdin=b"",
  )
  assert_eq(made.status, 0)
  assert_eq(made.stdout, b"")

  @harness.assert_observation(
    "mkdir/parents",
    "mkdir",
    {
      "status": made.status,
      "stdout": @harness.scenario_text(made.stdout),
      "parent": @fs.exists(work + "/parent"),
      "leaf": @fs.exists(work + "/parent/leaf"),
    },
    { "status": 0, "stdout": "", "parent": true, "leaf": true },
  )

  @fs.mkdir(work + "/parent-reference", permission=0o777)
  let snapshot = @harness.snapshot(work, observe=["mode"])
  assert_eq(
    snapshot.iter().find_first(item => item.path == "parent").unwrap().metadata["mode"],
    snapshot.iter().find_first(item => item.path == "parent-reference").unwrap().metadata["mode"],
  )
  assert_eq(
    snapshot.iter().find_first(item => item.path == "parent/leaf").unwrap().metadata["mode"],
    "700",
  )

  @harness.assert_observation(
    "mkdir/leaf-mode",
    "mkdir",
    Json(
      snapshot.iter().find_first(item => item.path == "parent/leaf").unwrap().metadata["mode"],
    ),
    Json("700"),
  )
  @harness.assert_mode_pair(
    "mkdir/parent-mode",
    "mkdir",
    snapshot.iter().find_first(item => item.path == "parent").unwrap().metadata["mode"],
    snapshot.iter().find_first(item => item.path == "parent-reference").unwrap().metadata["mode"],
  )

  @fs.symlink(work + "/link", target=source)
  let changed = scenario_run(
    work,
    root,
    "chmod",
    ["600", work + "/link"],
    stdin=b"",
  )
  assert_eq(changed.status, 0)
  assert_eq(changed.stdout, b"")
  let snapshot = @harness.snapshot(work, observe=["mode"])
  assert_eq(
    snapshot.iter().find_first(item => item.path == "source").unwrap().metadata["mode"],
    "600",
  )
  @fs.mkdir(work + "/recursive")
  @fs.symlink(work + "/recursive/link", target=source)
  let recursive = scenario_run(
    work,
    root,
    "chmod",
    ["-R", "700", work + "/recursive"],
    stdin=b"",
  )
  assert_eq(recursive.status, 0)
  let snapshot = @harness.snapshot(work, observe=["mode"])
  assert_eq(
    snapshot.iter().find_first(item => item.path == "source").unwrap().metadata["mode"],
    "600",
  )

  @harness.assert_observation(
    "chmod/recursive-link-skip",
    "chmod",
    {
      "status": recursive.status,
      "referent_mode": snapshot
      .iter()
      .find_first(item => item.path == "source")
      .unwrap().metadata["mode"],
    },
    { "status": 0, "referent_mode": "600" },
  )

  @fs.write_text(work + "/remove-me", "disposable")
  let removed = scenario_run(
    work,
    root,
    "rm",
    ["--no-preserve-root", work + "/remove-me"],
    stdin=b"",
  )
  assert_eq(removed.status, 0)
  assert_eq(removed.stdout, b"")
  assert_eq(removed.stderr, b"")
  assert_false(@fs.exists(work + "/remove-me"))

  @harness.assert_observation(
    "rm/ordinary-no-preserve-root",
    "rm",
    {
      "status": removed.status,
      "stdout": @harness.scenario_text(removed.stdout),
      "stderr": @harness.scenario_text(removed.stderr),
      "exists": @fs.exists(work + "/remove-me"),
    },
    { "status": 0, "stdout": "", "stderr": "", "exists": false },
  )
}
