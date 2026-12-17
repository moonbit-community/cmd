///|
async fn check_mutation_policy(
  run : PolicyRun,
  failures : Array[String],
) -> Unit {
  let fixture = root_path(run.work, "write-fixture-runner")
  @fs.mkdir(fixture)
  @fs.mkdir(root_path(fixture, "empty-dir"))
  @fs.write_file(root_path(fixture, "source"), b"policy-fixture\n")
  @fs.write_file(root_path(fixture, "backup-target"), b"old-target\n")
  @fs.write_file(root_path(fixture, "movable"), b"move-me\n")
  @fs.write_file(root_path(fixture, "removable"), b"remove-me\n")
  expect_denied(
    run,
    "read-workspace.json",
    "mkdir",
    [fixture + "/denied-dir"],
    None,
    failures,
  )
  expect_denied(
    run,
    "deny-all.json",
    "chmod",
    ["a=rwx", fixture + "/source"],
    None,
    failures,
  )
  expect_denied(
    run,
    "read-workspace.json",
    "touch",
    [fixture + "/denied-touch"],
    None,
    failures,
  )
  expect_denied(
    run,
    "read-workspace.json",
    "tee",
    [fixture + "/denied-tee"],
    Some(b"tee-input\n"),
    failures,
  )
  expect_denied(
    run,
    "read-workspace.json",
    "cp",
    ["--no-preserve=mode", fixture + "/source", fixture + "/denied-copy"],
    None,
    failures,
  )
  expect_denied(
    run,
    "read-workspace.json",
    "mv",
    [fixture + "/movable", fixture + "/denied-move"],
    None,
    failures,
  )
  expect_denied(
    run,
    "read-workspace.json",
    "rm",
    [fixture + "/removable"],
    None,
    failures,
  )
  expect_denied(
    run,
    "read-workspace.json",
    "rmdir",
    [fixture + "/empty-dir"],
    None,
    failures,
  )
  expect_denied(
    run,
    "read-workspace.json",
    "ln",
    ["-s", fixture + "/source", fixture + "/denied-link"],
    None,
    failures,
  )
  for
    denied_path in [
      "denied-dir", "denied-touch", "denied-tee", "denied-copy", "denied-move", "denied-link",
    ] {
    record_result(
      !@fs.exists(root_path(fixture, denied_path)),
      "\{denied_path}: denied operation left a side effect",
      failures,
    )
  }
  record_result(
    @fs.read_file(root_path(fixture, "backup-target")).binary() ==
    b"old-target\n" &&
    !@fs.exists(root_path(fixture, "backup-target.~1~")),
    "cp backup: denied operation changed target or left a backup",
    failures,
  )
  for preserved in ["movable", "removable", "empty-dir"] {
    record_result(
      @fs.exists(root_path(fixture, preserved)),
      "\{preserved}: denied operation removed fixture",
      failures,
    )
  }
  let policy = "read-write-policy.json"
  let mkdir = run.invoke(policy, "mkdir", [fixture + "/allowed-dir"])
  record_result(
    mkdir.status == 0,
    "mkdir: write policy rejected mutation",
    failures,
  )
  let touch = run.invoke(policy, "touch", [fixture + "/allowed-touch"])
  record_result(
    touch.status == 0,
    "touch: write policy rejected mutation",
    failures,
  )
  let tee = run.invoke(
    policy,
    "tee",
    [fixture + "/allowed-tee"],
    stdin=b"policy-fixture\n",
  )
  record_result(
    stdout_is(tee, b"policy-fixture\n"),
    "tee: write policy output mismatch",
    failures,
  )
  let cp = run.invoke(policy, "cp", [
    "--no-preserve=mode",
    fixture + "/source",
    fixture + "/allowed-copy",
  ])
  record_result(cp.status == 0, "cp: write policy rejected mutation", failures)
  let cp_backup = run.invoke(policy, "cp", [
    "--no-preserve=mode",
    "--backup=numbered",
    fixture + "/source",
    fixture + "/backup-target",
  ])
  record_result(
    cp_backup.status != 0 &&
    @harness.contains_bytes(cp_backup.stderr, "identity"),
    "cp backup: missing implementation must be distinguished from authorization",
    failures,
  )
  record_result(
    !@fs.exists(root_path(fixture, "backup-target.~1~")) &&
    @fs.read_file(root_path(fixture, "backup-target")).binary() ==
    b"old-target\n",
    "cp backup: unsupported overwrite must preserve target and avoid backup mutation",
    failures,
  )
  let chmod = run.invoke(policy, "chmod", ["a=rwx", fixture + "/source"])
  if @platform.permission_mutation_supported() {
    record_result(
      chmod.status == 0,
      "chmod: write policy rejected mutation",
      failures,
    )
  } else {
    record_result(
      chmod.status != 0 &&
      @harness.contains_bytes(chmod.stderr, "unsupported capability"),
      "chmod: unsupported capability was not reported",
      failures,
    )
    record_result(
      @fs.read_file(root_path(fixture, "source")).text() == "policy-fixture\n",
      "chmod: unsupported operation changed fixture contents",
      failures,
    )
  }
  let mv = run.invoke(policy, "mv", [
    fixture + "/movable",
    fixture + "/allowed-move",
  ])
  record_result(mv.status == 0, "mv: write policy rejected mutation", failures)
  if @platform.symbolic_link_creation_supported() {
    let ln = run.invoke(policy, "ln", [
      root_path(fixture, "source"),
      root_path(fixture, "allowed-link"),
      "-s",
    ])
    record_result(
      ln.status == 0,
      "ln: write policy rejected mutation",
      failures,
    )
    record_result(
      @fs.exists(root_path(fixture, "allowed-link")),
      "ln: allowed symbolic link missing",
      failures,
    )
  } else {
    let ln = run.invoke(policy, "ln", [
      "-s",
      fixture + "/source",
      fixture + "/allowed-link",
    ])
    record_result(
      ln.status != 0 &&
      @harness.contains_bytes(ln.stderr, "unsupported capability"),
      "ln: Windows must return stable unsupported capability",
      failures,
    )
  }
  let rm = run.invoke(policy, "rm", [fixture + "/removable"])
  record_result(rm.status == 0, "rm: write policy rejected mutation", failures)
  let rmdir = run.invoke(policy, "rmdir", [fixture + "/empty-dir"])
  record_result(
    rmdir.status == 0,
    "rmdir: write policy rejected mutation",
    failures,
  )
  for
    expected in [
      "allowed-dir", "allowed-touch", "allowed-tee", "allowed-copy", "allowed-move",
    ] {
    record_result(
      @fs.exists(root_path(fixture, expected)),
      "\{expected}: allowed mutation result missing",
      failures,
    )
  }
  for removed in ["movable", "removable", "empty-dir"] {
    record_result(
      !@fs.exists(root_path(fixture, removed)),
      "\{removed}: allowed removal did not take effect",
      failures,
    )
  }
  record_result(
    @fs.read_file(root_path(fixture, "allowed-copy")).text() ==
    "policy-fixture\n",
    "cp: copied content mismatch",
    failures,
  )
}
