///|
test "runtime index rejects duplicate identities and invalid release selections" {
  let entry : RegistryEntry = {
    behavior_id: "case:echo-value",
    command: "echo",
    status: "supported",
    implementation: "json-case",
    source: "tests/cases/echo.json",
    case_id: "echo-value",
    aliases: ["old-echo"],
    platforms: [],
    oracle_profile: "",
  }
  let command : ReleaseCommandMetadata = {
    name: "echo",
    package_name: "cli/echo",
    compare_profile: "gnu",
    supported_options: ["help", "version"],
    policy_sensitive: false,
    releasable: true,
    case_ids: Some(["echo-value"]),
    oracle_boundary: None,
  }
  let index : Registry = {
    schema: 3,
    entries: [entry],
    release_commands: [command],
  }
  let owners = validate(index)
  assert_eq(owners["old-echo"].case_id, entry.case_id)
  let fixture : @harness.Case = @json.from_json({
    "id": entry.case_id,
    "command": "echo",
    "args": [],
    "files": [],
    "environment": {},
    "expected_status": 0,
    "normalizations": [],
    "aliases": ["old-echo"],
  })
  ignore(validate(index, workspace_cases=[fixture]))
  let rejected = {
    ..fixture,
    expected_rejection: Some("unavailable"),
    expected_status: 1,
  }
  try validate(index, workspace_cases=[rejected]) catch {
    Failure(message) => assert_true(message.contains("expected rejection"))
  } noraise {
    _ => fail("rejection registered as supported")
  }
  for
    entries in [
      [],
      [entry, entry],
      [{ ..entry, aliases: [entry.behavior_id], }],
      [{ ..entry, aliases: [entry.case_id], }],
      [{ ..entry, aliases: [], }],
      [{ ..entry, platforms: ["windows"], }],
      [{ ..entry, source: "tests/cases/cat.json", }],
    ] {
    try validate({ ..index, entries, }, workspace_cases=[fixture]) catch {
      _ => ()
    } noraise {
      _ => fail("invalid case binding accepted")
    }
  }
  for
    invalid in [
      { ..command, case_ids: None, },
      { ..command, case_ids: Some([]), },
      { ..command, case_ids: Some(["echo-value", "old-echo"]), },
      { ..command, package_name: "cli/cat", },
      { ..command, case_ids: Some(["missing"]), },
      { ..command, case_ids: Some(["echo-value", "echo-value"]), },
      { ..command, supported_options: ["help", "help"], },
    ] {
    try validate({ ..index, release_commands: [invalid], }) catch {
      _ => ()
    } noraise {
      _ => fail("invalid release command accepted")
    }
  }
}
