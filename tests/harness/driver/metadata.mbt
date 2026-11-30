///|
#derive(FromJson)
struct MetadataObservation {
  status : Int32
  stdout : String
  stderr : String
  unread : String
}

///|
// A separate observer retains the inherited input descriptor after the command
// exits. Reading its remaining bytes detects even a partial stdin consumption.
async fn metadata_observer(args : ArrayView[String]) -> Unit {
  guard args.length() > 0 else { fail("metadata observer requires a command") }
  let (status, output, errors) = @process.collect_output(
    args[0],
    args[1:],
    stdin=@stdio.stdin,
  )
  let remaining = @stdio.stdin.read_all()
  let observation : Json = {
    "status": status,
    "stdout": @utf8.decode(output.binary()),
    "stderr": @utf8.decode(errors.binary()),
    "unread": @utf8.decode(remaining.binary()),
  }
  @stdio.stdout.write(observation.stringify())
}

///|
async fn invocation(
  name : String,
  root : String,
  args : Array[String],
  evidence : String,
  probe : String,
) -> (@harness.RunResult, Bool) {
  let completed = @harness.run_with_deadline(
    @fs.realpath(@env.args()[0]),
    ["--metadata-observer", ..@harness.command_line(root, name, args)],
    15000,
    stdin=b"metadata stdin must remain unread\n",
    cwd=evidence + "/work",
    extra_env=@harness.controlled_environment(Map([])),
  )
  if completed.cleanup_error is Some(error) {
    fail("metadata child cleanup: " + error)
  }
  guard !completed.timed_out else {
    fail("metadata probe deadline expired: " + probe)
  }
  guard completed.output.status == 0 else {
    fail(
      "metadata observer failed: " + @utf8.decode_lossy(completed.output.stderr),
    )
  }
  let observation : MetadataObservation = @json.from_json(
    @json.parse(@utf8.decode(completed.output.stdout)),
  )
  let unread = observation.unread == "metadata stdin must remain unread\n"
  if !unread {
    @fs.write_file(
      evidence + "/" + probe + ".stdin-remaining.bin",
      @utf8.encode(observation.unread),
    )
  }
  let actual : @harness.RunResult = {
    status: observation.status,
    stdout: @utf8.encode(observation.stdout),
    stderr: @utf8.encode(observation.stderr),
  }
  @fs.write_file(evidence + "/" + probe + ".stdout.bin", actual.stdout)
  @fs.write_file(evidence + "/" + probe + ".stderr.bin", actual.stderr)
  @fs.write_file(
    evidence + "/" + probe + ".status.txt",
    actual.status.to_string(),
  )
  (actual, unread)
}

///|
// Metadata runs in an empty work directory with controlled locale and unread
// stdin. An ordinary fixture can reuse it only if it needs no other setup.
fn shareable_metadata(fixture : @harness.Case) -> Bool {
  (fixture.args == ["--help"] || fixture.args == ["--version"]) &&
  fixture.comparison == Some("contract") &&
  fixture.expected_status == 0 &&
  fixture.expected_rejection is None &&
  fixture.expected_stderr_text == Some("") &&
  (
    (fixture.expected_stdout_text is Some(text) && !text.contains("${")) ||
    fixture.expected_stdout_sha256 is Some(_)
  ) &&
  fixture.stdin_text.unwrap_or("").is_empty() &&
  fixture.stdin_hex.unwrap_or("").is_empty() &&
  fixture.files.is_empty() &&
  fixture.environment.is_empty() &&
  fixture.cwd is None &&
  fixture.normalizations.is_empty() &&
  fixture.timeout_ms is None &&
  fixture.delay_ms is None &&
  fixture.host_platforms is None &&
  fixture.expected_files.unwrap_or([]).is_empty() &&
  fixture.inputs.unwrap_or([]).is_empty() &&
  fixture.related_commands.unwrap_or([]).is_empty() &&
  fixture.observe.unwrap_or([]).is_empty() &&
  fixture.expected_stdout_json is None &&
  fixture.isolated != Some(true)
}

///|
fn shared_metadata_contracts(
  selected : Array[@harness.Case],
  suites : Array[String],
) -> Map[String, Array[@harness.Case]] {
  let shared : Map[String, Array[@harness.Case]] = Map([])
  if suites.contains("metadata") && suites.contains("contract") {
    for fixture in selected {
      if fixture.comparison == Some("metadata") {
        shared[fixture.command] = []
      }
    }
    for fixture in selected {
      if shared.get(fixture.command) is Some(peers) &&
        shareable_metadata(fixture) &&
        !(suites.contains("oracle") && case_in_suites(fixture, ["oracle"])) {
        peers.push(fixture)
      }
    }
  }
  shared
}

///|
async fn metadata_reports(
  name : String,
  root : String,
  backend : String,
  directory : String,
  peers : Array[@harness.Case],
  probe~ : async (String, String, Array[String], String, String) -> (
    @harness.RunResult,
    Bool,
  ) = invocation,
) -> Array[@harness.CaseReport] {
  let started = @async.now()
  let evidence = directory + "/metadata-" + name
  let base : @harness.CaseReport = {
    id: "metadata:" + name,
    command: name,
    result: "pass",
    verification: "contract",
    stage: "complete",
    detail: "",
    platform: @harness.host_platform(),
    backend,
    source_version: "workspace",
    duration_ms: 0L,
    observations: [],
    missing_observations: [],
    local_contract: None,
    evidence: Some(evidence),
  }
  let captured : Map[String, @harness.RunResult] = Map([])
  let generic : @harness.CaseReport = try {
    @fs.mkdir(evidence)
    @fs.mkdir(evidence + "/work")
    let expected = @utf8.encode(
      name + " " + @harness.metadata_version(name) + "\n",
    )
    let probes : Array[(String, Array[String])] = [
      ("help", ["--help"]),
      ("version", ["--version"]),
    ]
    if [
        "cksum", "column", "csplit", "date", "diff", "env", "fmt", "fold", "gunzip",
        "gzip", "hexdump", "md5sum", "od", "patch", "realpath", "sed", "seq", "sha1sum",
        "sha512sum", "split", "strings", "tree", "unlink", "which", "zcat",
      ].contains(name) {
      probes.push(
        ("combined-version", ["--version", "metadata-unused-operand"]),
      )
    }
    if ["hexdump", "rg", "serve"].contains(name) {
      probes.push(("version-alias", ["-V"]))
    }
    let errors : Array[String] = []
    let mut outcome = "pass"
    for (label, args) in probes {
      let (actual, unread) = probe(name, root, args, evidence, label) catch {
        error => {
          outcome = "infra"
          errors.push(label + ": " + error.to_string())
          continue
        }
      }
      if args.length() == 1 {
        captured[args[0]] = actual
      }
      let correct_output = if label == "help" {
        let text = @utf8.decode(actual.stdout) catch { _ => "" }
        text.has_prefix("Usage: " + name) &&
        text.has_suffix("\n") &&
        text.contains("--help") &&
        text.contains("--version")
      } else {
        actual.stdout == expected
      }
      if !unread {
        errors.push(label + " consumed stdin")
      }
      if actual.status != 0 || actual.stderr != b"" || !correct_output {
        errors.push(label + " status, stdout or stderr differed")
      }
    }
    if outcome == "pass" && !errors.is_empty() {
      outcome = "fail"
    }
    {
      ..base,
      result: outcome,
      stage: match outcome {
        "infra" => "metadata-probe"
        "fail" => "assertion"
        _ => "complete"
      },
      detail: errors.join("; "),
      duration_ms: @async.now() - started,
      observations: if outcome == "infra" {
        []
      } else {
        ["status", "stdout", "stderr", "stdin-unread"]
      },
      missing_observations: if outcome == "infra" {
        ["status", "stdout", "stderr", "stdin-unread"]
      } else {
        []
      },
    }
  } catch {
    error =>
      {
        ..base,
        result: "infra",
        stage: "metadata-probe",
        detail: error.to_string(),
        duration_ms: @async.now() - started,
      }
  }
  let reports = [generic]
  for fixture in peers {
    let report = {
      ..base,
      id: fixture.id,
      source_version: fixture.source_version.unwrap_or("workspace"),
    }
    let arg = fixture.args[0]
    reports.push(
      match captured.get(arg) {
        Some(actual) => {
          let errors = @harness.check_contract(
            fixture,
            actual,
            evidence + "/work",
          )
          {
            ..report,
            result: if errors.is_empty() {
              "pass"
            } else {
              "fail"
            },
            stage: if errors.is_empty() {
              "complete"
            } else {
              "assertion"
            },
            detail: ["shared " + arg + " with " + generic.id, ..errors].join(
              "; ",
            ),
            observations: ["status", "stdout", "stderr"],
          }
        }
        None =>
          {
            ..report,
            result: "infra",
            stage: "metadata-probe",
            detail: generic.detail,
            missing_observations: ["status", "stdout", "stderr"],
          }
      },
    )
  }
  if reports.all(row => row.result == "pass") {
    @fs.rmdir(evidence, recursive=true) catch {
      error => {
        reports[0] = {
          ..generic,
          result: "infra",
          stage: "cleanup",
          detail: error.to_string(),
        }
        return reports
      }
    }
    return reports.map(row => { ..row, evidence: None, })
  }
  reports
}
