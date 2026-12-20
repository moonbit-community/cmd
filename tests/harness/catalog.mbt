///|
/// Generated indexes may refer to a source on another Windows drive. Such a
/// reference is absolute because no relative path exists between the roots.
fn case_reference_path(index_path : String, reference : String) -> String {
  let reference = @path.Path(reference)
  if reference.is_absolute() {
    reference.normalize().to_string()
  } else {
    @path.Path(index_path).dirname().join(reference).to_string()
  }
}

///|
/// Read the current schema and independent frozen collections without overlays.
pub async fn load_cases(path : String) -> Array[Case] {
  let value = @json.parse(@fs.read_text(path))
  guard value is { "schema": Number(2, ..), .. } else {
    fail("case collection requires schema 2: " + path)
  }
  if value is { "case_overrides": Array(files), .. } && !files.is_empty() {
    fail("case overlays are retired; use an independent collection")
  }
  let cases : Array[Case] = match value {
    { "cases": cases, .. } => @json.from_json(cases)
    _ => []
  }
  if value is { "case_files": Array(files), .. } {
    for file in files {
      guard file is String(file) else { fail("case_files must contain paths") }
      let source = case_reference_path(path, file)
      let contents = @json.parse(@fs.read_text(source))
      guard contents is { "schema": Number(2, ..), .. } else {
        fail("case collection requires schema 2: " + source)
      }
      guard contents is { "cases": selected, .. } else {
        fail("missing cases: \{source}")
      }
      let selected : Array[Case] = @json.from_json(selected)
      cases.append(selected)
    }
  }
  let seen : Set[String] = Set([])
  for item in cases {
    for id in [item.id, ..item.aliases.unwrap_or([])] {
      if seen.contains(id) {
        fail("duplicate case or alias: \{id}")
      }
      seen.insert(id)
    }
  }
  cases
}

///|
pub fn select_cases(
  cases : ArrayView[Case],
  commands : ArrayView[String],
  ids : ArrayView[String],
) -> Array[Case] raise Failure {
  // Check each filter independently, then intersect matches in corpus order.
  let by_command = Map::from_iter(commands.iter().map(name => (name, false)))
  let by_id = Map::from_iter(ids.iter().map(id => (id, false)))
  let matches = fn(
    requested : Map[String, Bool],
    primary : String,
    others : Array[String]?,
  ) -> Bool {
    if requested.is_empty() {
      return true
    }
    let mut found = requested.contains(primary)
    if found {
      requested[primary] = true
    }
    if others is Some(names) {
      for name in names {
        if requested.contains(name) {
          requested[name] = true
          found = true
        }
      }
    }
    found
  }
  let selected = cases.filter(item => {
    let command_match = matches(by_command, item.command, item.related_commands)
    let id_match = matches(by_id, item.id, item.aliases)
    command_match && id_match
  })
  for command in commands {
    guard by_command[command] else { fail("unknown command: \{command}") }
  }
  for id in ids {
    guard by_id[id] else { fail("unknown case: \{id}") }
  }
  guard !selected.is_empty() else { fail("empty case selection") }
  selected
}

///|
pub fn host_platform() -> String {
  match @async.platform {
    Linux => "linux"
    MacOS => "macos"
    Windows => "windows"
    @types.Platform::.. => "unknown"
  }
}

///|
pub fn Case::platform_applies(self : Case) -> Bool {
  match self.host_platforms {
    Some(platforms) =>
      platforms.contains(host_platform()) ||
      (platforms.contains("posix") && !(@async.platform is Windows))
    None => true
  }
}
