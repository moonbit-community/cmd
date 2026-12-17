///|
pub const METADATA_STDIN : String = "metadata stdin must remain unread\n"

///|
pub async fn metadata_version(name : String) -> String {
  if command_version(name) is Some(version) {
    return version
  }
  module_version(repository_root(), name)
}

///|
/// Read the exact version of a workspace command or its shared core.
pub async fn module_version(root : String, name : String) -> String {
  let directory = if name == "core" { "core" } else { "commands/" + name }
  parse_module_version(
    name,
    @fs.read_file(root + "/" + directory + "/moon.mod").text(),
  )
}

///|
fn parse_module_version(name : String, source : String) -> String raise {
  let parsed = @moon_config.parse_moon_mod(source)
  if parsed.diagnostics.errors.get(0) is Some(error) {
    fail(name + "/moon.mod: " + error.msg)
  }
  let mut package_name = ""
  let mut version = ""
  for statement in parsed.ast.0 {
    match statement {
      Assign({ key: "name", value: String(str~, ..), .. }) => package_name = str
      Assign({ key: "version", value: String(str~, ..), .. }) => version = str
      _ => ()
    }
  }
  guard package_name == "cli/" + name else {
    fail("missing or mismatched module name: " + name)
  }
  guard exact_version(version) else {
    fail("expected an exact module version: " + name)
  }
  version
}

///|
fn exact_version(version : String) -> Bool {
  fn number(part : StringView) -> Bool {
    !part.is_empty() &&
    (part.length() == 1 || !part.has_prefix("0")) &&
    part.iter().all(char => char is ('0'..<='9'))
  }
  fn identifiers(text : StringView, prerelease : Bool) -> Bool {
    text
    .split(".")
    .all(part => {
      !part.is_empty() &&
      part
      .iter()
      .all(char => char is ('0'..<='9' | 'a'..<='z' | 'A'..<='Z' | '-')) &&
      (
        !prerelease ||
        part.length() == 1 ||
        !part.has_prefix("0") ||
        part.iter().any(char => !(char is ('0'..<='9')))
      )
    })
  }
  let release = match version.split_once("+") {
    Some((release, build)) => {
      guard identifiers(build, false) else { return false }
      release
    }
    None => version[:]
  }
  let core = match release.split_once("-") {
    Some((core, tag)) => {
      guard identifiers(tag, true) else { return false }
      core
    }
    None => release
  }
  core.split(".").collect() is [major, minor, patch] &&
  number(major) &&
  number(minor) &&
  number(patch)
}

///|
pub async fn metadata_contract_snapshot(cases : Array[Case]) -> Json {
  let expectations : Map[String, Json] = Map([])
  for fixture in cases {
    if fixture.comparison == Some("metadata") {
      let version = metadata_version(fixture.command)
      expectations[fixture.id] = {
        "observer_schema": 1,
        "version_stdout": fixture.command + " " + version + "\n",
        "status": 0,
        "stderr": "",
        "stdin_unread": METADATA_STDIN,
        "help_prefix": "Usage: " + fixture.command,
        "help_required": ["--help", "--version"],
        "help_final_lf": true,
      }
    }
  }
  Json(expectations)
}
