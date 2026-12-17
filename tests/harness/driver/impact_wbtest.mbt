///|
test "tool dependency and package configuration changes require differential execution" {
  for
    path in [
      "tools/moon.mod", "tools/metadata/moon.pkg", "tools/release/moon.pkg", "commands/removed/moon.mod",
      ".gitattributes", "build/inputs.json",
    ] {
    let (scope, reason, selected) = oracle_impact(
      Some([path]),
      ["cat", "sort"],
      [],
    )
    assert_eq(scope, "all")
    assert_eq(reason, "shared or unclassified execution input: " + path)
    assert_eq(selected, ["cat", "sort"])
  }
  assert_eq(
    oracle_impact(Some(["tools/README.md"]), ["cat", "sort"], []),
    ("none", "no functional changes", []),
  )
}

///|
async test "selected differential preserves the pinned image through both option parsers" {
  let root = @fs.tmpdir(prefix="cmd-selection-options-")
  defer @fs.rmdir(root, recursive=true)
  let current = @harness.run_with_deadline("git", ["rev-parse", "HEAD"], 15000)
  assert_eq(current.output.status, 0)
  let head = @utf8.decode(current.output.stdout).trim().to_owned()
  let selection : Json = {
    "schema": 1,
    "commit": head,
    "scope": "commands",
    "reason": "test selection",
    "commands": ["cat"],
    "case_ids": ["selected-cat"],
    "changed_paths": ["commands/cat/internal/driver/main.mbt"],
  }
  let path = root + "/selection.json"
  @fs.write_file(path, selection.stringify())
  let image = "sha256:" + "a".repeat(64)
  let oracle = @harness.parse_oracle_options([
    "--run-oracle-selection",
    path,
    root + "/report",
    "--oracle-image",
    image,
    "--oracle-profile",
    root + "/profile.json",
  ])
  let (args, plan) = expand_oracle_selection(oracle.arguments)
  let parsed = parse_driver_options(args, root, root + "/manifest.json")
  assert_eq(parsed.oracle_image, image)
  assert_eq(plan.unwrap().case_ids, ["selected-cat"])
  assert_eq(parsed.suites, ["oracle"])
  assert_eq(parsed.jobs, 2)
  assert_eq(oracle.profile_path, root + "/profile.json")
  try
    expand_oracle_selection(["--run-oracle-selection", path, root + "/report"])
  catch {
    _ => ()
  } noraise {
    _ => fail("selected differential lost its pinned oracle")
  }
}

///|
async test "shared filesystem events select either consumer without duplicate alias execution" {
  let cases = @harness.load_cases(
    workspace_root() + "/tests/cases/manifest.json",
  )
  for command in ["find", "test"] {
    let selected = @harness.select_cases(cases, [command], []).filter(fixture => {
      case_in_suites(fixture, ["oracle"])
    })
    for
      id in [
        "metadata-relations", "f29-sparse-size", "f29-predicate-errors", "f29-special-kinds",
        "f29-subsecond-order",
      ] {
      assert_eq(
        selected.filter(fixture => fixture.id == id).length(),
        1,
        msg=command + ": " + id,
      )
    }
  }
  for
    (id, old_id) in [
      ("metadata-relations", "f29-metadata-selectors-oracle"),
      ("f29-subsecond-order", "f29-subsecond-order-oracle"),
      ("tee-output-errors", "tee-output-errors-oracle"),
      ("mktemp-option-effects", "mktemp-option-effects-oracle"),
    ] {
    let selected = @harness.select_cases(cases, [], [id, old_id])
    assert_eq(selected.map(fixture => fixture.id), [id])
    assert_true(case_in_suites(selected[0], ["oracle"]))
    assert_true(case_in_suites(selected[0], ["scenarios"]))
  }
}

///|
test "impact selection keeps rename sources and destinations and fails closed" {
  assert_eq(
    changed_paths(
      "R100\u0000commands/curl/a.mbt\u0000commands/wget/a.mbt\u0000D\u0000tests/fixtures/network/deleted.json\u0000",
    ),
    [
      "commands/curl/a.mbt", "commands/wget/a.mbt", "tests/fixtures/network/deleted.json",
    ],
  )
  for
    malformed in [
      "M\u0000", "M\u0000x", "Z\u0000x\u0000", "R100\u0000x\u0000", "Rbad\u0000x\u0000y\u0000",
      "C101\u0000x\u0000y\u0000",
    ] {
    try changed_paths(malformed) catch {
      _ => ()
    } noraise {
      _ => fail("malformed change list passed")
    }
  }
  let commands = ["curl", "wget"]
  let fixture : @harness.Case = @json.from_json({
    "id": "cookies",
    "command": "curl",
    "related_commands": ["wget"],
    "inputs": ["tests/fixtures/network/cookies.json"],
    "args": [],
    "files": [],
    "environment": {},
    "normalizations": [],
    "expected_status": 0,
  })
  for
    path in [
      "core/netops/url.mbt", "moon.work", "tests/harness/driver/impact.mbt", "tests/fixtures/unknown.json",
      ".github/workflows/check.yml",
    ] {
    assert_eq(oracle_impact(Some([path]), commands, [fixture]).0, "all")
  }
  assert_eq(oracle_impact(None, commands, [fixture]).0, "all")
  assert_eq(oracle_impact(Some([]), commands, [fixture]).0, "all")
  assert_eq(
    oracle_impact(Some(["README.md", "commands/curl/README.md"]), commands, [
      fixture,
    ]).0,
    "none",
  )
  for path in ["commands/wget/moon.mod", "commands/wget/README.mbt.md"] {
    assert_eq(oracle_impact(Some([path]), commands, [fixture]).2, ["wget"])
  }
  assert_eq(
    oracle_impact(Some(["tests/cases/curl.json"]), commands, [fixture]).2,
    ["curl"],
  )
  assert_eq(
    oracle_impact(Some(["tests/fixtures/network/cookies.json"]), commands, [
      fixture,
    ]).2,
    commands,
  )
}

///|
async test "registered fixture absence cannot disappear from a selected run" {
  let root = @fs.tmpdir(prefix="oracle-input-test-")
  defer @fs.rmdir(root, recursive=true)
  @fs.write_file(root + "/present.json", "{}")
  let fixture : @harness.Case = @json.from_json({
    "id": "fixture",
    "command": "cat",
    "args": [],
    "files": [],
    "environment": {},
    "normalizations": [],
    "expected_status": 0,
  })
  validate_case_inputs(root, [{ ..fixture, inputs: Some(["present.json"]), }])
  for
    inputs in [
      ["absent.json"],
      ["present.json", "present.json"],
      ["../outside"],
    ] {
    try
      validate_case_inputs(root, [{ ..fixture, inputs: Some(inputs), }])
    catch {
      _ => ()
    } noraise {
      _ => fail("invalid fixture input passed")
    }
  }
}

///|
test "a parity change selects the owners of the case index, option inventory and generated catalog" {
  let commands = ["jq", "jqlog", "sort"]
  let index = "tests/cases/index.json"
  let inventory = "tests/fixtures/oracle/option-spellings.json"
  let catalog = "tests/harness/catalog/options_generated.mbt"
  let index_rows : Json = {
    "schema": 3,
    "entries": [
      { "command": "jq", "behavior_id": "case:one", "case_id": "before" },
      { "command": "", "behavior_id": "shared-policy" },
    ],
  }
  let spelling : Json = {
    "commands": {
      "jq": { "spellings": ["--seq"], "source": "upstream", "reference": "jq" },
    },
  }
  let generated =
    #|// Generated by tools/metadata from command options.json declarations.
    #|
    #|///|
    #|fn command_options(name : String) -> Array[String] {
    #|  match name {
    #|    "jq" =>
    #|      [
    #|        "raw-output",
    #|      ]
    #|    "sort" => []
    #|    _ => abort("unregistered command option declaration")
    #|  }
    #|}
    #|
  let files = [
    "commands/jq/options.json", "tests/cases/jq.json", index, inventory, catalog,
  ]
  let metadata : Map[String, Array[String]] = Map([])
  for
    (path, before, after) in [
      (
        index,
        index_rows.stringify(),
        index_rows.stringify().replace(old="before", new="after"),
      ),
      (
        inventory,
        spelling.stringify(),
        spelling.stringify().replace(old="--seq", new="--stream"),
      ),
      (catalog, generated, generated.replace(old="raw-output", new="seq")),
    ] {
    metadata[path] = changed_metadata_commands(
      metadata_rows(path, before),
      metadata_rows(path, after),
      commands,
    )
    assert_eq(metadata[path], ["jq"])
  }
  assert_eq(oracle_impact(Some(files), commands, [], metadata~).2, [
    "jq", "jqlog",
  ])
  assert_eq(
    oracle_impact(Some([..files, "core/io.mbt"]), commands, [], metadata~).0,
    "all",
  )
  let old = metadata_rows(index, index_rows.stringify())
  let moved = metadata_rows(
    index,
    index_rows.stringify().replace(old="\"jq\"", new="\"sort\""),
  )
  assert_eq(changed_metadata_commands(old, moved, commands), ["jq", "sort"])
  let deleted = metadata_rows(
    index, "{\"schema\":3,\"entries\":[{\"command\":\"\",\"behavior_id\":\"shared-policy\"}]}",
  )
  assert_eq(changed_metadata_commands(old, deleted, commands), ["jq"])
  assert_eq(
    changed_metadata_commands(
      old,
      metadata_rows(index, index_rows.stringify(indent=4)),
      commands,
    ),
    [],
  )
  for
    (path, source) in [
      (index, "{\"schema\":4,\"entries\":[]}"),
      (index, "{\"schema\":3,\"entries\":[],\"shared\":true}"),
      (inventory, "{\"commands\":{\"jq\":false}}"),
      (inventory, spelling.stringify().replace(old="\"--seq\"", new="false")),
      (
        catalog,
        generated.replace(old="\"raw-output\",", new="some_function(),"),
      ),
      (catalog, generated.replace(old="abort(", new="other(")),
    ] {
    try metadata_rows(path, source) catch {
      _ => ()
    } noraise {
      _ => fail("unclassified metadata passed: " + path)
    }
    assert_eq(oracle_impact(Some([path]), commands, []).0, "all")
  }
  for
    rows in [
      metadata_rows(
        index,
        index_rows
        .stringify()
        .replace(old="shared-policy", new="changed-policy"),
      ),
      metadata_rows(
        index,
        index_rows.stringify().replace(old="\"jq\"", new="\"unknown\""),
      ),
    ] {
    try changed_metadata_commands(old, rows, commands) catch {
      _ => ()
    } noraise {
      _ => fail("unregistered owner passed")
    }
  }
}

///|
async test "a missing comparison revision selects the full oracle suite" {
  let dir = @fs.tmpdir(prefix="cmd-oracle-baseline-")
  defer @fs.rmdir(dir, recursive=true)
  let output = dir + "/selection.json"
  select_oracle_changes(
    workspace_root(),
    "absent-oracle-baseline",
    "HEAD",
    output,
  )
  let selection : OracleSelection = @json.from_json(
    @json.parse(@fs.read_file(output).text()),
  )
  assert_eq(selection.scope, "all")
  let root = workspace_root()
  let cases = @harness.load_cases(root + "/tests/cases/manifest.json")
  let registry = @catalog.load(root + "/tests/cases/index.json")
  let expected = cases.filter(fixture => case_in_suites(fixture, ["oracle"]))
  let selected = checked_oracle_cases(selection, cases, registry)
  assert_eq(selected.map(item => item.id), expected.map(item => item.id))
  let pinned = expected[0]
  let disconnected = {
    ..pinned,
    comparison: Some("contract"),
    oracle: Some(false),
  }
  // A registered comparison cannot disappear just because the same missing
  // route was used to build both the selection and the expected ID set.
  let changed = cases.map(item => {
    if item.id == pinned.id {
      disconnected
    } else {
      item
    }
  })
  try oracle_cases(changed, selection.commands, registry) catch {
    error => assert_true(error.to_string().contains(pinned.id))
  } noraise {
    _ => fail("orphaned oracle registration passed")
  }
  let cat = expected.filter(item => {
    item.command == "cat" || item.related_commands.unwrap_or([]).contains("cat")
  })
  let partial = {
    ..selection,
    scope: "commands",
    commands: ["cat"],
    case_ids: cat.map(item => item.id),
  }
  assert_eq(
    checked_oracle_cases(partial, cases, registry).length(),
    cat.length(),
  )
  for
    invalid in [
      { ..selection, case_ids: [expected[0].id], },
      { ..partial, scope: "all", },
      { ..partial, case_ids: [cat[0].id], },
      { ..partial, case_ids: [..partial.case_ids, cat[0].id], },
      { ..partial, case_ids: selection.case_ids, },
    ] {
    try checked_oracle_cases(invalid, cases, registry) catch {
      _ => ()
    } noraise {
      _ => fail("inconsistent oracle selection accepted")
    }
  }
}
