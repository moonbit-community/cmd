///|
async test "workspace discovery resolves nested module and runner working directories" {
  let temporary = @fs.tmpdir(prefix="mooncmd-workspace-root")
  defer (@fs.remove(temporary, recursive=true) catch { _ => () })
  let root = @fs.realpath(temporary)
  for
    directory in [
      "commands", "tests/harness/catalog", "tests/harness/driver/deeper",
    ] {
    @fs.mkdir(root + "/" + directory, recursive=true)
  }
  @fs.write_text(root + "/moon.work", "members = []")
  @fs.write_text(root + "/tests/moon.mod", "name = \"test/workspace\"")
  for
    directory in [
      root,
      root + "/tests",
      root + "/tests/harness/driver",
      root + "/tests/harness/driver/deeper",
    ] {
    assert_eq(workspace_root(start=directory), root)
  }
  @fs.remove(root + "/moon.work")
  let missing = try {
    ignore(workspace_root(start=root + "/tests/harness/driver"))
    false
  } catch {
    error => error.to_string().contains("cannot locate cmd workspace root")
  }
  assert_true(missing)
}

///|
async test "workspace inputs preserve caller paths and default outputs stay explicit" {
  let temporary = @fs.tmpdir(prefix="mooncmd-workspace-paths")
  defer (@fs.remove(temporary, recursive=true) catch { _ => () })
  let root = @fs.realpath(temporary)
  let caller = root + "/tests/harness/driver"
  @fs.mkdir(caller, recursive=true)
  @fs.mkdir(root + "/_build/native", recursive=true)
  @fs.write_text(root + "/tests/cases.json", "{}")
  @fs.write_text(caller + "/local.json", "{}")
  let cases_path = @fs.realpath(root + "/tests/cases.json")
  let local_path = @fs.realpath(caller + "/local.json")
  let native_path = @fs.realpath(root + "/_build/native")
  assert_eq(workspace_input(root, "tests/cases.json", start=caller), cases_path)
  assert_eq(workspace_input(root, "../../cases.json", start=caller), cases_path)
  assert_eq(workspace_input(root, "local.json", start=caller), local_path)
  assert_eq(workspace_input(root, "_build/native", start=caller), native_path)
  assert_eq(
    workspace_input(root, root + "/tests/cases.json", start=caller),
    cases_path,
  )
  assert_eq(
    workspace_output("reports/new-run", start=caller),
    @path.Path(caller + "/reports/new-run").normalize().to_string(),
  )
  assert_eq(
    workspace_output(root + "/test-reports/default", start=caller),
    @path.Path(root + "/test-reports/default").normalize().to_string(),
  )
}

///|
async test "cohort selection requires its unique typed registry owner" {
  let root = workspace_root()
  let registry = @catalog.load(workspace_path(root, "tests/cases/index.json"))
  let owners = @catalog.validate(registry)
  let fixtures = registered_cohort_cases(owners)
  assert_eq(fixtures.length(), @scenarios.cohort_cases().length())
  let https = fixtures
    .iter()
    .find_first(item => item.id == "compat-https")
    .unwrap()
  assert_eq(https.host_platforms, Some(["posix"]))
  let catalog = owners["cohort:compat-catalog"]
  owners["cohort:compat-catalog"] = { ..catalog, platforms: ["excluded"], }
  let excluded = registered_cohort_cases(owners)
    .iter()
    .find_first(item => item.id == "compat-catalog")
    .unwrap()
  let skipped = @scenarios.execute_cohort(
    excluded, "missing", "wasm", root, "missing",
  )
  assert_eq(skipped.result, "skip")
  assert_eq(skipped.stage, "platform")
  assert_eq(skipped.observations, [])
  assert_eq(@harness.result_integrity_errors([excluded], [skipped]), [])
  owners.remove("cohort:compat-catalog")
  let refused = try {
    ignore(registered_cohort_cases(owners))
    false
  } catch {
    error => error.to_string().contains("registered typed binding")
  }
  assert_true(refused)
}

///|
async test "declared differential cases require oracle bindings on every host" {
  let root = workspace_root()
  let registry = @catalog.load(workspace_path(root, "tests/cases/index.json"))
  let fixtures = @harness.load_cases(
    workspace_path(root, "tests/cases/manifest.json"),
  )
  let owners = @catalog.validate(registry, workspace_cases=fixtures)
  assert_false(oracle_profiles(fixtures, owners).is_empty())
  let differential = fixtures.filter(fixture => fixture.oracle == Some(true))
  assert_false(differential.is_empty())
  let fixture = differential[0]
  owners[fixture.id] = { ..owners[fixture.id], oracle_profile: "", }
  try oracle_profiles([fixture], owners) catch {
    Failure(message) =>
      assert_true(message.contains("registered oracle profile"))
  } noraise {
    _ => fail("an unbound differential case must fail before execution")
  }
}
