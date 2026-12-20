///|
async fn command_names(root : String) -> Array[String] {
  let names : Array[String] = []
  for name in @fs.readdir(root) {
    if @fs.kind(root + "/" + name) is Directory &&
      @fs.exists(root + "/" + name + "/moon.mod") {
      names.push(name)
    }
  }
  names.sort()
  names
}

///|
fn dependency_manifest_field(text : String, key : String) -> String raise {
  let prefix = key + " = "
  let values = []
  for line in text.split("\n") {
    if line.trim().strip_prefix(prefix) is Some(value) {
      values.push(value.to_owned())
    }
  }
  guard values.length() == 1 else {
    fail("dependency inventory requires one " + key + " field")
  }
  guard @json.parse(values[0]) is String(value) else {
    fail("dependency inventory requires a quoted " + key + " field")
  }
  value
}

///|
fn dependency_manifest_imports(text : String) -> Array[String] raise {
  let imports = []
  let mut in_imports = false
  let mut blocks = 0
  for line in text.split("\n") {
    let line = line.trim()
    if line == "import {" {
      blocks += 1
      in_imports = true
    } else if in_imports && line == "}" {
      in_imports = false
    } else if in_imports && line != "" {
      let literal = line.strip_suffix(",").unwrap_or(line).trim().to_owned()
      guard @json.parse(literal) is String(coordinate) else {
        fail("dependency inventory requires registry coordinates")
      }
      imports.push(coordinate)
    }
  }
  guard blocks <= 1 && !in_imports else {
    fail("dependency inventory accepts at most one complete import block")
  }
  imports
}

///|
async test "workspace dependency manifests keep one async baseline and the selected local core coordinate" {
  let root = @harness.repository_root() + "/"
  let core = @fs.read_file(root + "core/moon.mod").text()
  assert_eq(dependency_manifest_field(core, "name"), "cli/core")
  let candidate_core_coordinate = "cli/core@" +
    dependency_manifest_field(core, "version")
  guard @json.parse(@fs.read_file(root + "tests/release/latest.json").text())
    is { "core_version": String(published_core), .. } else {
    fail("published manifest must name its core coordinate")
  }
  let published_core_coordinate = "cli/core@" + published_core
  let jq_coordinate = "cli/jq@" +
    dependency_manifest_field(
      @fs.read_file(root + "commands/jq/moon.mod").text(),
      "version",
    )
  // A newer core publication does not upgrade unchanged consumers' exact pins.
  let retained_core_coordinates = [
    "cli/core@0.11.3", "cli/core@0.11.12", "cli/core@0.11.63", "cli/core@0.11.69",
    "cli/core@0.11.73", "cli/core@0.11.74", "cli/core@0.11.75", "cli/core@0.11.77",
    "cli/core@0.11.78", "cli/core@0.11.79", "cli/core@0.11.80", "cli/core@0.11.81",
    "cli/core@0.11.82", "cli/core@0.11.83", "cli/core@0.11.84", "cli/core@0.11.85",
    "cli/core@0.11.86", "cli/core@0.11.87", "cli/core@0.11.88", "cli/core@0.11.89",
    "cli/core@0.11.90", "cli/core@0.11.91",
  ]
  let contracts = commands().map(contract => contract.name)
  contracts.sort()
  let commands = command_names(root + "commands")
  assert_eq(commands, contracts)
  let independent = [
    "echo", "false", "jqlog", "serve", "sleep", "true", "typst",
  ]
  let modules = ["core", "tests", "tools"]
  for command in commands {
    modules.push("commands/" + command)
  }
  for directory in modules {
    let text = @fs.read_file(root + directory + "/moon.mod").text()
    let expected_name = if directory == "core" {
      "cli/core"
    } else if directory == "tests" {
      "mooxCLI/cmd-tests"
    } else if directory == "tools" {
      "mooxCLI/cmd-tools"
    } else {
      "cli/" + directory.strip_prefix("commands/").unwrap().to_owned()
    }
    assert_eq(dependency_manifest_field(text, "name"), expected_name)
    let imports = dependency_manifest_imports(text)
    if directory == "commands/jqlog" {
      assert_eq(
        imports.filter(coordinate => coordinate.has_prefix("cli/jq@")),
        [jq_coordinate],
      )
    }
    let legacy_async = imports.filter(coordinate => {
      coordinate.has_prefix("moonbitlang/async@")
    })
    assert_true(
      legacy_async.is_empty() || legacy_async == ["moonbitlang/async@0.22.11"],
    )
    let needs_core = directory == "tests" ||
      (
        directory.has_prefix("commands/") &&
        !independent.contains(
          directory.strip_prefix("commands/").unwrap().to_owned(),
        )
      )
    let core_imports = imports.filter(coordinate => {
      coordinate.has_prefix("cli/core@")
    })
    if needs_core {
      assert_eq(core_imports.length(), 1)
      // Workspace overrides may use a newer local core without changing the
      // selected released dependency. A candidate version does not upgrade pins.
      if directory == "tests" {
        assert_eq(core_imports, [candidate_core_coordinate])
      } else {
        assert_true(
          retained_core_coordinates.contains(core_imports[0]) ||
          [published_core_coordinate, candidate_core_coordinate].contains(
            core_imports[0],
          ),
        )
      }
    } else {
      assert_eq(core_imports, [])
    }
  }
  let members = []
  for line in @fs.read_file(root + "moon.work").text().split("\n") {
    let line = line.trim()
    if line.has_prefix("\"") {
      let literal = line.strip_suffix(",").unwrap_or(line).trim().to_owned()
      guard @json.parse(literal) is String(module_path) else {
        fail("workspace member must be a quoted module path")
      }
      members.push(
        module_path.strip_prefix("./").unwrap_or(module_path[:]).to_owned(),
      )
    }
  }
  modules.sort()
  members.sort()
  assert_eq(members, modules)
}
