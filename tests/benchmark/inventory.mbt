///|
priv struct Inventory {
  manifest : Json
  catalog : Json
  rows : Array[FunctionalWorkload]
  commands : Set[String]
  cases : Array[@harness.Case]
  witnesses : Set[String]
}

///|
async fn functional_inventory(options : Map[String, String]) -> Inventory {
  let path = options.get("--manifest").unwrap_or("tests/benchmark/real.json")
  let raw = @json.parse(@fs.read_file(path).text())
  let manifest : FunctionalManifest = @json.from_json(raw)
  guard manifest.schema == 3 else {
    fail("benchmark inventory requires schema3 complete real-source workloads")
  }
  let commands = match options.get("--commands") {
    Some(selection) => {
      let names = selection.split(",").map(name => name.to_owned()).to_array()
      let seen : Set[String] = Set([])
      for name in names {
        guard !name.is_empty() &&
          !seen.contains(name) &&
          manifest.workloads.any(row => row.command == name) else {
          fail("unknown, empty or duplicate benchmark command: " + name)
        }
        seen.insert(name)
      }
      seen
    }
    None => real_command_scope()
  }
  let rows = manifest.workloads.filter(row => commands.contains(row.command))
  let errors = functional_workload_errors(manifest.workloads)
  guard errors.is_empty() else { fail(errors.join("; ")) }
  let catalog = @json.parse(
    @fs.read_file(
      real_registry_path(real_text(real_field(raw, "source_catalog"))),
    ).text(),
  )
  let coverage = @json.parse(
    @fs.read_file(
      real_registry_path(real_text(real_field(raw, "coverage_registry"))),
    ).text(),
  )
  let cases = @harness.load_cases(real_registry_path(manifest.case_corpus))
  let witnesses = validate_real_suite(
    raw,
    catalog,
    coverage,
    manifest.workloads,
    commands,
    cases,
  )
  { manifest: raw, catalog, rows, commands, cases, witnesses, }
}
