///|
#derive(FromJson)
priv struct PublishedSelection {
  schema : Int32
  candidate : Bool?
  base_manifest : String
  case_ids : Array[String]
  extra_cases : Array[Json]
}

///|
fn PublishedSelection::expectation_path(
  self : PublishedSelection,
  manifest : String,
  current : String,
) -> String raise {
  guard self.schema == 2 else { fail("published selection requires schema 2") }
  guard self.extra_cases.is_empty() else {
    fail("published cases must come from the selected expectation file")
  }
  guard !self.case_ids.is_empty() && !self.case_ids.contains("") else {
    fail("published acceptance requires nonempty case IDs")
  }
  // Candidate output may live outside tests/release. Only this marker binds
  // to the workspace, never to an adjacent checkout or a historical manifest.
  if self.candidate == Some(true) &&
    self.base_manifest == "../cases/manifest.json" {
    return current
  }
  guard @harness.safe_relative_path(self.base_manifest) else {
    fail("unsafe published case path")
  }
  @path.Path(manifest).dirname().join(Path(self.base_manifest)).to_string()
}

///|
async fn load_published_cases(
  path : String,
  current : String,
  eligible : Map[String, Bool],
) -> Array[@harness.Case] {
  let selection : PublishedSelection = @json.from_json(
    @json.parse(@fs.read_text(path)),
  )
  let cases = @harness.load_cases(selection.expectation_path(path, current))
  let selected = @harness.select_cases(cases, [], selection.case_ids)
  // Diagnostic filters may name a case twice. A release inventory cannot
  // count the original ID and an alias as two separate expectations.
  guard selected.length() == selection.case_ids.length() else {
    fail("duplicate published case or alias")
  }
  for fixture in selected {
    guard eligible.get(fixture.command) == Some(true) else {
      fail("invalid primary release eligibility: " + fixture.command)
    }
  }
  selected
}

///|
async fn published_coordinates(
  cases : Array[@harness.Case],
  eligible : Map[String, Bool],
  read_version~ : async (String) -> String,
) -> Map[String, String] {
  let names : Set[String] = Set([])
  for fixture in cases {
    names.insert(fixture.command)
    for related in fixture.related_commands.unwrap_or([]) {
      guard eligible.get(related) is Some(releasable) else {
        fail("unknown related command: " + related)
      }
      if releasable {
        names.insert(related)
      }
    }
  }
  let coordinates : Map[String, String] = Map([])
  for contract in @catalog.commands() {
    let name = contract.name
    if names.contains(name) {
      coordinates[name] = "cli/" + name + "@" + read_version(name)
    }
  }
  guard !names.is_empty() && coordinates.length() == names.length() else {
    fail("empty or incomplete release command inventory")
  }
  coordinates
}

///|
fn missing_wasm_asset(
  stderr : Bytes,
  name : String,
  coordinate : String,
) -> Bool {
  let message = @utf8.decode_lossy(stderr)
    .replace_all(old="\r\n", new="\n")
    .trim()
  if message == "Error: Prebuilt wasm asset does not exist" {
    return true
  }
  // MoonX fetches the checksum before the binary. Either can still be pending.
  guard message.strip_suffix(
      "\n\nCaused by:\n    registry returned HTTP 404 (Not Found)",
    )
    is Some(error) else {
    return false
  }
  error == "Error: failed to download `\{name}.wasm.sha256` for `\{coordinate}`" ||
  error == "Error: failed to download `\{name}.wasm` for `\{coordinate}`"
}

///|
async fn prime_published_commands(
  coordinates : Map[String, String],
  reports : Array[@harness.CaseReport],
  wasm_retries~ : Int32 = 0,
  pause~ : async () -> Unit = () => @async.sleep(10000),
  execute~ : async (String, Array[String], Int32) -> @harness.TimedRun = (
    program,
    args,
    timeout,
  ) => @harness.run_with_deadline(program, args, timeout),
) -> Bool {
  // Share one retry budget across the release, regardless of its size.
  let mut retries_left = wasm_retries
  for name, coordinate in coordinates {
    let start = @async.now()
    let version = @harness.command_version(name).unwrap()
    let (status, detail, observations) = try {
      let args = @harness.command_args("", name, ["--version"])
      let result = for ;; {
        let run = execute(@harness.command_program(), args, 120000)
        guard retries_left > 0 &&
          !run.timed_out &&
          run.cleanup_error is None &&
          run.output.status != 0 &&
          run.output.stdout == b"" &&
          missing_wasm_asset(run.output.stderr, name, coordinate) else {
          break run
        }
        println("Waiting for the MoonX Wasm asset for " + coordinate)
        retries_left -= 1
        pause()
      }
      let output = result.output
      let observed = ["status", "stdout", "stderr"]
      if result.cleanup_error is Some(error) {
        ("infra", "cleanup failed: " + error, observed)
      } else if result.timed_out {
        ("fail", "version probe timed out", observed)
      } else if output.status != 0 ||
        output.stderr != b"" ||
        output.stdout != @utf8.encode(name + " " + version + "\n") {
        (
          "fail",
          "status=\{output.status}, stdout=\{output.stdout}, stderr=" +
          @utf8.decode_lossy(output.stderr),
          observed,
        )
      } else {
        ("pass", "", observed)
      }
    } catch {
      error => ("infra", error.to_string(), [])
    }
    @harness.append_report(reports, {
      id: "published-resolution:" + name,
      command: name,
      result: status,
      verification: "availability",
      stage: "published-resolution",
      detail: if status == "pass" {
        ""
      } else {
        coordinate + ": " + detail
      },
      platform: @harness.host_platform(),
      backend: "moonx",
      source_version: version,
      duration_ms: @async.now() - start,
      observations,
      missing_observations: [],
      local_contract: None,
      evidence: None,
    })
    if status != "pass" {
      return false
    }
  }
  true
}
