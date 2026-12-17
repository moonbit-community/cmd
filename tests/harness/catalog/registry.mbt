///|
/// Runtime case selection and publication policy. This index contains no
/// change-impact declarations or execution evidence requirements.
#derive(FromJson, ToJson, Debug)
pub(all) struct RegistryEntry {
  behavior_id : String
  command : String
  status : String
  implementation : String
  source : String
  case_id : String
  aliases : Array[String]
  platforms : Array[String]
  oracle_profile : String
}

///|
#derive(FromJson, ToJson, Debug)
pub(all) struct Registry {
  schema : Int32
  entries : Array[RegistryEntry]
  release_commands : Array[ReleaseCommandMetadata]
}

///|
pub fn RegistryEntry::is_case(self : RegistryEntry) -> Bool {
  self.implementation == "json-case"
}

///|
pub async fn load(path : String) -> Registry raise Failure {
  try {
    let index = @json.parse(
      @fs.read_file(@harness.repository_path(path)).text(),
    )
    guard index is { "schema": Number(3, ..), "entries": entries, .. } else {
      fail("current runtime index schema required")
    }
    let policy = @json.parse(
      @fs.read_file(@harness.repository_path("tests/release/policy.json")).text(),
    )
    guard policy is { "schema": Number(1, ..), "commands": rows, .. } else {
      fail("current release policy schema required")
    }
    let release_commands : Array[ReleaseCommandMetadata] = @json.from_json(rows)
    check_release_inventory(release_commands)
    { schema: 3, entries: @json.from_json(entries), release_commands, }
  } catch {
    error => fail("cannot read test index: " + error.to_string())
  }
}

///|
fn validate_source(entry : RegistryEntry) -> Unit raise Failure {
  let id = entry.behavior_id
  if entry.command.is_empty() && entry.implementation != "policy-test" {
    fail("missing command: " + id)
  }
  guard entry.status is ("supported" | "boundary") else {
    fail("unknown test status: " + id)
  }
  if !entry.is_case() && !entry.case_id.is_empty() {
    fail("unexpected case ID: " + id)
  }
  let expected_source = match entry.implementation {
    "json-case" => {
      guard !entry.case_id.is_empty() && id == "case:" + entry.case_id else {
        fail("invalid case ID: " + id)
      }
      "tests/cases/" + entry.command + ".json"
    }
    "stateful-scenario" => {
      guard id.strip_prefix("scenario:") is Some(name) && !name.is_empty() else {
        fail("invalid scenario ID: " + id)
      }
      "tests/scenarios/dispatch.mbt::" + name.to_owned()
    }
    "compatibility-cohort" | "policy-test" => {
      let prefix = if entry.implementation == "policy-test" {
        "policy:"
      } else {
        "cohort:"
      }
      guard id.strip_prefix(prefix) is Some(name) && !name.is_empty() else {
        fail("invalid cohort ID: " + id)
      }
      "tests/scenarios/cohorts.mbt::" + name.to_owned()
    }
    "metadata-probe" => {
      guard id == "metadata:" + entry.command else {
        fail("invalid metadata ID: " + id)
      }
      "tests/harness/driver/metadata.mbt"
    }
    _ => fail("unknown test implementation: " + entry.implementation)
  }
  guard entry.source == expected_source else {
    fail("incorrect test source: " + id)
  }
}

///|
// Only the mutable workspace has a one-to-one relationship with the index.
// Published and diagnostic collections can use older IDs or a subset.
fn validate_workspace_cases(
  cases : Array[@harness.Case],
  owners : Map[String, RegistryEntry],
  registered : Int32,
) -> Unit raise Failure {
  let mut bindings = cases.length()
  for fixture in cases {
    guard owners.get(fixture.id) is Some(entry) &&
      entry.case_id == fixture.id &&
      entry.command == fixture.command &&
      entry.platforms == fixture.host_platforms.unwrap_or([]) else {
      fail("case binding mismatch: " + fixture.id)
    }
    if fixture.expected_rejection is Some(_) && entry.status != "boundary" {
      fail("expected rejection requires a boundary: " + fixture.id)
    }
    let aliases = fixture.aliases.unwrap_or([])
    // Qualified aliases also preserve older benchmark behavior references.
    if !entry.aliases.is_empty() || !aliases.is_empty() {
      guard entry.aliases.filter(key => !key.has_prefix("case:")) == aliases &&
        entry.aliases.all(key => {
          match key.strip_prefix("case:") {
            Some(name) => aliases.contains(name.to_owned())
            None => true
          }
        }) else {
        fail("case alias mismatch: " + fixture.id)
      }
    }
    if fixture.comparison is Some("scenario" | "oracle-scenario") {
      guard owners.get("scenario:" + fixture.id) is Some(scenario) &&
        scenario.implementation == "stateful-scenario" &&
        scenario.behavior_id == "scenario:" + fixture.id &&
        scenario.command == fixture.command &&
        scenario.platforms == entry.platforms &&
        scenario.aliases == aliases.map(name => "scenario:" + name) &&
        scenario.oracle_profile == entry.oracle_profile else {
        fail("scenario binding mismatch: " + fixture.id)
      }
      bindings += 1
    }
  }
  guard bindings == registered else {
    fail("unreferenced case or scenario in test index")
  }
}

///|
/// Index the executable IDs and the stable behavior IDs together so that
/// release and oracle selection resolve aliases to the same owner.
pub fn validate(
  registry : Registry,
  workspace_cases? : Array[@harness.Case],
) -> Map[String, RegistryEntry] raise Failure {
  guard registry.schema == 3 else { fail("unsupported test index schema") }
  let owners : Map[String, RegistryEntry] = Map(
    [],
    capacity=registry.entries.length() * 2,
  )
  let mut registered = 0
  for entry in registry.entries {
    validate_source(entry)
    if entry.is_case() {
      guard !owners.contains(entry.case_id) else {
        fail("duplicate case ID: " + entry.case_id)
      }
      owners[entry.case_id] = entry
    }
    if entry.is_case() || entry.implementation == "stateful-scenario" {
      registered += 1
    }
    for key in [entry.behavior_id, ..entry.aliases] {
      guard !key.is_empty() && !owners.contains(key) else {
        fail("duplicate or empty test ID: " + key)
      }
      owners[key] = entry
    }
    for platform in entry.platforms {
      guard platform is ("linux" | "macos" | "windows" | "posix") else {
        fail("unknown platform: " + platform)
      }
    }
  }
  if workspace_cases is Some(cases) {
    validate_workspace_cases(cases, owners, registered)
  }
  validate_release_commands(registry.release_commands, owners)
  owners
}

///|
pub extend RegistryEntry with FromJson::{from_json}

///|
pub extend RegistryEntry with ToJson::{to_json}

///|
pub extend RegistryEntry with @debug.Debug::{to_repr}

///|
pub extend Registry with FromJson::{from_json}

///|
pub extend Registry with ToJson::{to_json}

///|
pub extend Registry with @debug.Debug::{to_repr}
