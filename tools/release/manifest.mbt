///|
async fn write_candidate(output : String, candidate : Json) -> Unit {
  // An output argument can point to the published snapshot or its case file.
  let replace = @fs.exists(output)
  if replace && @fs.file_size(output) > 0L {
    guard @json.parse(@fs.read_file(output).text()) is { "candidate": True, .. } else {
      fail("refusing to replace a non-candidate file: " + output)
    }
  }
  let pending = output + ".pending"
  let file = @fs.create(pending, allow_existing=false)
  errdefer @fs.remove(pending, allow_missing=true)
  {
    defer file.close()
    file.write(candidate.stringify(indent=2) + "\n")
  }
  @fs.rename(pending, output, replace~)
}

///|
async fn generate_candidate(output : String) -> Unit {
  let root = @harness.repository_root()
  let registry = @catalog.load("tests/cases/index.json")
  let cases = @harness.load_cases(root + "/tests/cases/manifest.json")
  let owners = @catalog.validate(registry, workspace_cases=cases)
  let commands = registry.release_commands.filter(row => row.releasable)
  commands.sort_by((a, b) => a.name.lexical_compare(b.name))
  let rows : Array[Json] = []
  let ids : Array[String] = []
  for command in commands {
    let version = @harness.module_version(root, command.name)
    rows.push({
      "name": command.name,
      "package_name": command.package_name,
      "version": version,
      "published": false,
      "compare_profile": command.compare_profile,
      "supported_options": command.supported_options,
      "policy_sensitive": command.policy_sensitive,
    })
    for id in command.case_ids.unwrap_or([]) {
      ids.push(owners[id].case_id)
    }
  }
  ids.sort()
  let candidate : Json = {
    "schema": 2,
    "candidate": true,
    "core_version": @harness.module_version(root, "core"),
    "base_manifest": "../cases/manifest.json",
    "commands": rows,
    "case_ids": ids,
    "extra_cases": [],
  }
  write_candidate(output, candidate)
  println(
    "Prepared \{commands.length()} candidate coordinates; no packages were published.",
  )
}
