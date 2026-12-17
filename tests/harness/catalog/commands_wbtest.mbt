///|
async test "command contracts match the release policy and metadata probes" {
  let catalog = commands()
  let registry = load("tests/cases/index.json")
  let policy = Map::from_iter(
    registry.release_commands.iter().map(row => (row.name, row.releasable)),
  )
  let probes = registry.entries
    .filter(entry => entry.implementation == "metadata-probe")
    .map(entry => entry.command)
  let names = catalog.map(item => item.name)
  assert_eq(Set(names).length(), names.length())
  names.sort()
  probes.sort()
  assert_eq(names, probes)
  assert_eq(policy.length(), names.length())
  for contract in catalog {
    assert_eq(policy.get(contract.name), Some(releasable(contract)))
  }
  assert_true(find("cat") is Some({ tier: Core, .. }))
  assert_true(find("timeout") is Some({ tier: Restricted, .. }))
}

///|
test "every command contract declares common metadata options" {
  for item in commands() {
    assert_true(item.options.contains("help"))
    assert_true(item.options.contains("version"))
  }
}

///|
test "only timeout requires process-group cancellation" {
  for name in ["make", "sh", "xargs"] {
    guard find(name) is Some(contract) else {
      fail("missing command contract: \{name}")
    }
    assert_false(contract.capabilities.contains(ProcessGroupCancellation))
    assert_true(releasable(contract))
  }
  guard find("timeout") is Some(timeout) else {
    fail("missing command contract: timeout")
  }
  assert_true(timeout.capabilities.contains(ProcessGroupCancellation))
  assert_false(releasable(timeout))
}

///|
test "catalog records shared child launch outcomes without owning diagnostics" {
  guard find("env") is Some(environment) else { fail("missing env contract") }
  assert_eq(environment.exit_codes, [0, 125, 126, 127])
  guard find("xargs") is Some(xargs) else { fail("missing xargs contract") }
  assert_eq(xargs.exit_codes, [0, 1, 2, 123, 124, 125, 126, 127])
}

///|
test "rg does not advertise unsupported DFA budgets or indexing" {
  guard find("rg") is Some(contract) else { fail("missing rg contract") }
  for option in ["dfa-size-limit", "index", "x-crud", "x-force", "x-path"] {
    assert_false(contract.options.contains(option))
  }
}
