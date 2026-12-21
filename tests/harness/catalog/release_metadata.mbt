///|
/// Release support and case selection. Candidate package versions are read
/// separately from current moon.mod files.
#derive(FromJson, ToJson, Debug)
pub(all) struct ReleaseCommandMetadata {
  name : String
  package_name : String
  compare_profile : String
  supported_options : Array[String]
  policy_sensitive : Bool
  releasable : Bool
  case_ids : Array[String]?
  oracle_boundary : String?
}

///|
// Check the complete policy when loading it. A missing command would
// otherwise disappear from both the candidate and its acceptance run.
fn check_release_inventory(
  rows : Array[ReleaseCommandMetadata],
) -> Unit raise Failure {
  let policy = Map::from_iter(
    rows.iter().map(row => (row.name, row.releasable)),
  )
  let catalog = commands()
  guard policy.length() == catalog.length() else {
    fail("release policy must cover the command catalog")
  }
  for contract in catalog {
    guard policy.get(contract.name) == Some(releasable(contract)) else {
      fail("release eligibility mismatch: " + contract.name)
    }
  }
}

///|
fn validate_release_commands(
  commands : Array[ReleaseCommandMetadata],
  owners : Map[String, RegistryEntry],
) -> Unit raise Failure {
  let names : Set[String] = Set([])
  for command in commands {
    if command.name == "" || names.contains(command.name) {
      fail(
        "registry: duplicate or empty release command '" + command.name + "'",
      )
    }
    names.insert(command.name)
    if command.package_name != "cli/" + command.name {
      fail("registry: release package mismatch '" + command.name + "'")
    }
    if command.compare_profile == "" {
      fail("registry: release compare profile required '" + command.name + "'")
    }
    let options : Set[String] = Set([])
    for option in command.supported_options {
      if option == "" || options.contains(option) {
        fail(
          "registry: duplicate or empty release option '" + command.name + "'",
        )
      }
      options.insert(option)
    }
    let ids : Set[String] = Set([])
    for id in command.case_ids.unwrap_or([]) {
      guard owners.get(id) is Some(entry) &&
        entry.is_case() &&
        entry.command == command.name &&
        !id.has_prefix("case:") else {
        fail(
          "registry: release case binding mismatch '" +
          command.name +
          "::" +
          id +
          "'",
        )
      }
      if ids.contains(entry.case_id) {
        fail(
          "registry: duplicate release case '" + command.name + "::" + id + "'",
        )
      }
      ids.insert(entry.case_id)
    }
    if command.releasable && ids.is_empty() {
      fail("registry: missing release cases for " + command.name)
    }
    if !command.releasable && !ids.is_empty() {
      fail(
        "registry: nonreleasable command selects release cases '" +
        command.name +
        "'",
      )
    }
  }
}

///|
pub extend ReleaseCommandMetadata with @json.FromJson::{from_json}

///|
pub extend ReleaseCommandMetadata with ToJson::{to_json}

///|
pub extend ReleaseCommandMetadata with @debug.Debug::{to_repr}
