///|
const PANEL_PAIRS : Int32 = 9

///|
const SLOWDOWN_LIMIT : Double = 1.05

///|
fn panel_number(value : Json, field : String) -> Double raise {
  guard value is Object(fields) &&
    fields.get(field) is Some(Number(number, ..)) &&
    finite_positive(number) else {
    fail("missing/invalid panel duration: " + field)
  }
  number
}

///|
fn panel_drift(a : Double, b : Double) -> Double {
  (a - b).abs() / (a / 2.0 + b / 2.0)
}

///|
fn panel_rows(report : Json) -> Map[String, Json] {
  let index : Map[String, Json] = Map([])
  for row in real_array(real_field(report, "rows")) {
    guard row is { "workload": { "id": String(id), .. }, .. } &&
      !index.contains(id) else {
      return Map([])
    }
    index[id] = row
  }
  index
}

///|
fn combine_panel_windows(
  first : Json,
  second : Json,
  expected : Array[String],
  old_new : Bool,
) -> Json {
  let left = panel_rows(first)
  let right = panel_rows(second)
  let result : Array[Json] = []
  let mut complete = !expected.is_empty() &&
    Set(expected).length() == expected.length() &&
    left.length() == expected.length() &&
    right.length() == expected.length() &&
    [first, second].all(report => {
      report is { "sampled": True, .. } &&
      real_field(report, "schema") == Json(3) &&
      real_field(report, "probe_pairs") == Json(PANEL_PAIRS)
    })
  let mut passed = [first, second].all(report => {
    report is { "passed": True, "artifact_integrity": True, .. }
  })
  for id in expected {
    guard left.get(id) is Some(a) && right.get(id) is Some(b) else {
      complete = false
      result.push({
        "id": id,
        "passed": false,
        "detail": "missing or duplicate required row",
      })
      continue
    }
    let am = real_field(a, "probe")
    let bm = real_field(b, "probe")
    let ready = real_field(a, "workload") == real_field(b, "workload") &&
      [a, b].all(row => {
        row
        is {
          "status": String("checked"),
          "probe": { "complete": True, .. },
          ..
        } &&
        real_field(real_field(row, "probe"), "pairs") == Json(PANEL_PAIRS)
      })
    complete = complete && ready
    let correct = ready &&
      am is { "passed": True, .. } &&
      bm is { "passed": True, .. }
    let verdict : Json = try {
      let ac = panel_number(am, "candidate_median_us")
      let bc = panel_number(bm, "candidate_median_us")
      let ar = panel_number(am, "upstream_median_us")
      let br = panel_number(bm, "upstream_median_us")
      let cd = panel_drift(ac, bc)
      let rd = panel_drift(ar, br)
      let qualified = correct &&
        cd <= DRIFT_LIMIT &&
        rd <= DRIFT_LIMIT &&
        (!old_new || (ac / ar <= SLOWDOWN_LIMIT && bc / br <= SLOWDOWN_LIMIT))
      passed = passed && qualified
      {
        "id": id,
        "passed": qualified,
        "candidate_drift": cd,
        "reference_drift": rd,
        "first_ratio": ac / ar,
        "second_ratio": bc / br,
      }
    } catch {
      error => {
        complete = false
        { "id": id, "passed": false, "detail": error.to_string() }
      }
    }
    result.push(verdict)
  }
  {
    "passed": complete && passed,
    "complete": complete,
    "rows": result,
    "required_rows": expected.length(),
    "windows": 2,
    "scope": "exact selected real-source rows; no general performance or upstream parity claim",
  }
}

///|
async fn freeze_wasm_root(
  root : String,
  target : String,
  commands : Set[String],
  identities : Array[(String, String)],
) -> String {
  let nested = @fs.exists(root + "/cli")
  @fs.mkdir(target + "/cli", recursive=true)
  for command in commands {
    @fs.mkdir(target + "/cli/" + command)
    let source = if nested {
      @harness.wasm_path(root, command)
    } else {
      root + "/" + command + "/" + command + ".wasm"
    }
    let copy = @harness.wasm_path(target, command)
    identities.push((copy, freeze_benchmark_file(source, copy)))
  }
  target
}

///|
async fn panel_child(
  program : String,
  args : Array[String],
  log : String,
) -> Int32 {
  let capture = @process.redirect_to_file(log)
  defer capture.close()
  @process.run(program, args, stdout=Shared(capture), stderr=Shared(capture)).exit_code
}

///|
async fn run_panels(options : Map[String, String]) -> Bool {
  let output = options.get("--report-dir").unwrap_or("")
  let corpus = options.get("--corpus-root").unwrap_or("")
  guard @path.Path(output).is_absolute() && @path.Path(corpus).is_absolute() else {
    fail("panels require fresh absolute report and genuine corpus roots")
  }
  for
    key in ["--wasm-root", "--moonrun", "--oracle-bin", "--correctness-driver"] {
    guard options.get(key) is Some(value) && @path.Path(value).is_absolute() else {
      fail("panels require explicit absolute " + key)
    }
  }
  guard !options.contains("--probe-pairs") && !options.contains("--window") else {
    fail("unified panels fix two windows of nine measured pairs")
  }
  let inventory = functional_inventory(options)
  let rows = inventory.rows
  guard inventory.manifest is Object(fields) else {
    fail("all new panels use the unified real-corpus schema3 manifest")
  }
  @fs.mkdir(output, recursive=true, allow_existing=false)
  @fs.mkdir(output + "/tools/oracle", recursive=true)
  let fixed : Array[(String, String)] = []
  @fs.mkdir(output + "/policy/tests/cases/generated", recursive=true)
  @fs.mkdir(output + "/policy/tests/benchmark", recursive=true)
  let actual = options.copy()
  let commands = inventory.commands
  actual["--wasm-root"] = freeze_wasm_root(
    options["--wasm-root"],
    output + "/input-candidate",
    commands,
    fixed,
  )
  if options.get("--baseline-wasm-root") is Some(root) {
    actual["--baseline-wasm-root"] = freeze_wasm_root(
      root,
      output + "/input-baseline",
      commands,
      fixed,
    )
  }
  for
    (key, name) in [
      ("--moonrun", "moonrun"),
      ("--correctness-driver", "correctness-driver"),
    ] {
    let target = output +
      "/tools/" +
      name +
      (if @async.platform is Windows { ".exe" } else { "" })
    fixed.push(
      (target, freeze_benchmark_file(options[key], target, executable=true)),
    )
    actual[key] = target
  }
  let program = output +
    "/tools/benchmark" +
    (if @async.platform is Windows { ".exe" } else { "" })
  fixed.push(
    (
      program,
      freeze_benchmark_file(
        @fs.realpath(@env.args()[0]),
        program,
        executable=true,
      ),
    ),
  )
  for name in benchmark_references(rows) {
    let suffix = "/" +
      name +
      (if @async.platform is Windows { ".exe" } else { "" })
    let source = options["--oracle-bin"] + suffix
    fixed.push(
      (
        output + "/tools/oracle" + suffix,
        freeze_benchmark_file(
          source,
          output + "/tools/oracle" + suffix,
          executable=true,
        ),
      ),
    )
  }
  actual["--oracle-bin"] = output + "/tools/oracle"
  let frozen = fields.copy()
  for
    (field, name) in [
      ("source_catalog", "sources.json"),
      ("coverage_registry", "coverage.json"),
    ] {
    let source = real_registry_path(
      real_text(real_field(inventory.manifest, field)),
    )
    let target = output + "/" + name
    fixed.push((target, freeze_benchmark_file(source, target)))
    frozen[field] = Json(target)
  }
  let case_path = output + "/cases.json"
  let command_catalog = @json.parse(@fs.read_text("tests/cases/manifest.json"))
  write_json(case_path, {
    "schema": 2,
    "commands": real_field(command_catalog, "commands"),
    "cases": Json(inventory.cases),
  })
  for path in ["tests/cases/index.json", "tests/benchmark/protection.json"] {
    fixed.push((path, @harness.sha256_file(path)))
    fixed.push(
      (
        output + "/policy/" + path,
        freeze_benchmark_file(path, output + "/policy/" + path),
      ),
    )
  }
  fixed.push((case_path, @harness.sha256_file(case_path)))
  frozen["case_corpus"] = Json(case_path)
  let frozen_manifest = output + "/manifest.json"
  write_json(frozen_manifest, Json(frozen))
  fixed.push((frozen_manifest, @harness.sha256_file(frozen_manifest)))
  let windows : Array[Json] = []
  let statuses : Array[Int32] = []
  for window in 0..<2 {
    let target = output + "/window-" + window.to_string()
    let args = [
      "probe",
      "--manifest",
      frozen_manifest,
      "--wasm-root",
      actual["--wasm-root"],
      "--moonrun",
      actual["--moonrun"],
      "--correctness-driver",
      actual["--correctness-driver"],
      "--oracle-bin",
      actual["--oracle-bin"],
      "--corpus-root",
      corpus,
      "--report-dir",
      target,
      "--probe-pairs",
      PANEL_PAIRS.to_string(),
      "--window",
      window.to_string(),
    ]
    if options.get("--commands") is Some(names) {
      args.append(["--commands", names])
    }
    if actual.get("--baseline-wasm-root") is Some(root) {
      args.append(["--baseline-wasm-root", root])
    }
    statuses.push(panel_child(program, args, target + ".log"))
    windows.push(
      if @fs.exists(target + "/report.json") {
        @json.parse(@fs.read_text(target + "/report.json"))
      } else {
        Json::null()
      },
    )
    write_json(output + "/panels.json", {
      "passed": false,
      "complete": false,
      "completed_windows": windows.length(),
      "exit_statuses": Json(statuses),
    })
  }
  let combined = combine_panel_windows(
    windows[0],
    windows[1],
    rows.map(row => row.id),
    actual.contains("--baseline-wasm-root"),
  )
  let mut intact = true
  for (path, expected) in fixed {
    if @harness.sha256_file(path) != expected {
      intact = false
    }
  }
  let passed = statuses.all(status => status == 0) &&
    combined is { "passed": True, .. } &&
    intact
  write_json(output + "/artifact-identities.json", Json(fixed))
  write_json(output + "/panels.json", {
    "schema": 3,
    "passed": passed,
    "complete": real_field(combined, "complete"),
    "artifact_integrity": intact,
    "windows": 2,
    "comparison": combined,
    "required_workloads": rows.length(),
    "commands": Json(commands.to_array()),
    "exit_statuses": Json(statuses),
    "scope": "one data-driven real-corpus suite; independent local contracts precede each timing window; no command-specific runner or synthetic timing input",
    "general_performance_acceptance": false,
    "upstream_parity": false,
    "blind_holdout": false,
  })
  passed
}
