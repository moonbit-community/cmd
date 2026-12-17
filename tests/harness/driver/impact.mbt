///|
#derive(ToJson, FromJson)
priv struct OracleSelection {
  schema : Int32
  commit : String
  comparison_base : String?
  scope : String
  reason : String
  commands : Array[String]
  case_ids : Array[String]
  changed_paths : Array[String]
}

///|
fn changed_paths(data : String) -> Array[String] raise {
  if data == "" {
    return []
  }
  let fields = data.split("\u0000").map(StringView::to_owned).collect()
  guard fields.last() == Some("") else { fail("unterminated Git change list") }
  let paths : Array[String] = []
  let mut index = 0
  while index < fields.length() - 1 {
    let status = fields[index]
    index += 1
    let count = match status {
      "A" | "D" | "M" | "T" | "U" => 1
      _ if status.length() == 4 &&
        (status[0] == 'R' || status[0] == 'C') &&
        status[1:].iter().all(c => c is ('0'..<='9')) &&
        status[1:] <= "100" => 2
      _ => fail("unknown Git change status")
    }
    for _ in 0..<count {
      guard fields.get(index) is Some(path) && @harness.safe_relative_path(path) else {
        fail("invalid Git change path")
      }
      paths.push(path)
      index += 1
    }
  }
  paths
}

///|
async fn expand_oracle_selection(
  args : Array[String],
) -> (Array[String], OracleSelection?) {
  if args.get(0) != Some("--run-oracle-selection") {
    return (args, None)
  }
  guard args
    is ["--run-oracle-selection", path, report, "--oracle-image", image] else {
    fail("selected differential requires its pinned oracle image")
  }
  let selection : OracleSelection = @json.from_json(
    @json.parse(@fs.read_file(path).text()),
  )
  guard selection.schema == 1 &&
    ["all", "commands"].contains(selection.scope) &&
    !selection.case_ids.is_empty() else {
    fail("empty or invalid required differential selection")
  }
  let current = @harness.run_with_deadline("git", ["rev-parse", "HEAD"], 15000)
  guard current.output.status == 0 &&
    !current.timed_out &&
    current.cleanup_error is None &&
    @utf8.decode(current.output.stdout).trim() == selection.commit else {
    fail("differential selection commit mismatch")
  }
  (
    [
      "--suite", "oracle", "--jobs", "2", "--report-dir", report, "--oracle-image",
      image,
    ],
    Some(selection),
  )
}

///|
fn oracle_cases(
  all : Array[@harness.Case],
  commands : Array[String],
  registry : @catalog.Registry,
) -> Array[@harness.Case] raise {
  if commands.is_empty() {
    return []
  }
  let registered : Set[String] = Set([])
  for entry in registry.entries {
    if entry.is_case() && entry.oracle_profile != "" {
      registered.insert(entry.case_id)
    }
  }
  let cases = []
  let covered : Set[String] = Set([])
  for fixture in @harness.select_cases(all, commands, []) {
    let routed = case_in_suites(fixture, ["oracle"])
    guard routed == registered.contains(fixture.id) else {
      fail("oracle route differs from registered profile: " + fixture.id)
    }
    if routed {
      cases.push(fixture)
      covered.insert(fixture.command)
      for related in fixture.related_commands.unwrap_or([]) {
        covered.insert(related)
      }
    }
  }
  for command in commands {
    guard covered.contains(command) ||
      registry.release_commands.any(item => {
        item.name == command &&
        !item.oracle_boundary.unwrap_or("").trim().is_empty()
      }) else {
      fail("empty required oracle selection: " + command)
    }
  }
  cases
}

///|
fn checked_oracle_cases(
  selection : OracleSelection,
  all : Array[@harness.Case],
  registry : @catalog.Registry,
) -> Array[@harness.Case] raise {
  let commands = Set::from_array(selection.commands)
  guard !commands.is_empty() && commands.length() == selection.commands.length() else {
    fail("empty or duplicate oracle command selection")
  }
  if selection.scope == "all" {
    let catalog = @catalog.commands()
    guard commands.length() == catalog.length() &&
      catalog.all(item => commands.contains(item.name)) else {
      fail("incomplete full oracle command selection")
    }
  }
  let cases = oracle_cases(all, selection.commands, registry)
  let ids = Set::from_array(selection.case_ids)
  guard ids.length() == selection.case_ids.length() &&
    ids.length() == cases.length() &&
    cases.all(fixture => ids.contains(fixture.id)) else {
    fail("oracle selection does not match the requested commands")
  }
  cases
}

///|
fn oracle_impact(
  paths : Array[String]?,
  commands : Array[String],
  cases : Array[@harness.Case],
  metadata~ : Map[String, Array[String]] = Map([]),
) -> (String, String, Array[String]) {
  guard paths is Some(paths) && !paths.is_empty() else {
    return ("all", "comparison baseline unavailable or empty", commands)
  }
  let selected : Set[String] = Set([])
  let consumers : Map[String, Set[String]] = Map([])
  for fixture in cases {
    guard fixture.inputs is Some(inputs) else { continue }
    for path in inputs {
      let owners = consumers.get_or_init(path, () => Set([]))
      owners.insert(fixture.command)
      for command in fixture.related_commands.unwrap_or([]) {
        owners.insert(command)
      }
    }
  }
  for path in paths {
    if consumers.get(path) is Some(owners) {
      for command in owners {
        selected.insert(command)
      }
    }
    if command_metadata(path) {
      guard metadata.get(path) is Some(owners) else {
        return ("all", "unclassified shared metadata: " + path, commands)
      }
      for command in owners {
        selected.insert(command)
      }
      continue
    }
    let source = [".mbt", ".mbti", ".mbtx", ".mbt.md"].any(suffix => {
      path.has_suffix(suffix)
    })
    if !source &&
      (
        path.has_prefix("docs/") ||
        path.contains("/docs/") ||
        path.has_suffix("LICENSE") ||
        path.has_suffix("LICENSE.txt") ||
        path.has_suffix("README.md") ||
        (
          path.has_suffix(".md") &&
          !path.contains("/fixtures/") &&
          !path.contains("/testdata/")
        )
      ) {
      continue
    }
    let parts = path.split("/").map(StringView::to_owned).collect()
    if parts.length() >= 3 &&
      parts[0] == "commands" &&
      commands.contains(parts[1]) {
      selected.insert(parts[1])
      continue
    }
    if parts is ["tests", "cases", file] && file.has_suffix(".json") {
      let command = file[:file.length() - 5].to_owned()
      if commands.contains(command) {
        selected.insert(command)
        continue
      }
    }
    if consumers.contains(path) {
      continue
    }
    return ("all", "shared or unclassified execution input: " + path, commands)
  }
  // jqlog consumes the jq engine, including changes attributed via metadata.
  if selected.contains("jq") && commands.contains("jqlog") {
    selected.insert("jqlog")
  }
  let result = selected.iter().collect()
  result.sort()
  if result.is_empty() {
    ("none", "no functional changes", [])
  } else {
    ("commands", "registered command and fixture consumers", result)
  }
}

///|
async fn select_oracle_changes(
  root : String,
  base : String,
  head : String,
  output : String,
) -> Unit {
  let all = @harness.load_cases(root + "/tests/cases/manifest.json")
  validate_case_inputs(root, all)
  let commands = @catalog.commands().map(command => command.name)
  let diff = @harness.run_with_deadline(
    "git",
    ["diff", "--name-status", "-z", "--find-renames", base, head, "--"],
    15000,
    cwd=root,
  )
  let paths = if diff.output.status == 0 &&
    !diff.timed_out &&
    diff.cleanup_error is None {
    Some(changed_paths(@utf8.decode(diff.output.stdout))) catch {
      _ => None
    }
  } else {
    None
  }
  let metadata = Map([])
  for path in paths.unwrap_or([]) {
    if command_metadata(path) {
      let owners = changed_metadata_commands(
        revision_metadata(root, base, path),
        revision_metadata(root, head, path),
        commands,
      ) catch {
        _ => continue // Leave unreadable or unclassified changes on the full path.
      }
      metadata[path] = owners
    }
  }
  let (scope, reason, affected) = oracle_impact(paths, commands, all, metadata~)
  let registry = @catalog.load(root + "/tests/cases/index.json")
  let cases = oracle_cases(all, affected, registry)
  let scope = if scope != "none" && cases.is_empty() { "none" } else { scope }
  let reason = if !affected.is_empty() && cases.is_empty() {
    "explicit registered upstream boundaries: " + affected.join(", ")
  } else {
    reason
  }
  let selection : OracleSelection = {
    schema: 1,
    commit: head,
    comparison_base: Some(base),
    scope,
    reason,
    commands: affected,
    case_ids: cases.map(fixture => fixture.id),
    changed_paths: paths.unwrap_or([]),
  }
  @fs.write_file(
    output,
    @json.to_json(selection).stringify(indent=2) + "\n",
    create_mode=CreateNew,
  )
  println(
    "Oracle scope: " +
    scope +
    "; " +
    reason +
    "; cases=" +
    cases.length().to_string(),
  )
}

///|
async fn validate_case_inputs(
  root : String,
  cases : Array[@harness.Case],
) -> Unit {
  for fixture in cases {
    guard fixture.inputs is Some(inputs) else { continue }
    let seen : Set[String] = Set([])
    for path in inputs {
      guard @harness.safe_relative_path(path) && !seen.contains(path) else {
        fail(fixture.id + ": invalid fixture input: " + path)
      }
      seen.insert(path)
      guard @fs.exists(workspace_path(root, path)) else {
        fail(fixture.id + ": missing fixture input: " + path)
      }
    }
  }
}
