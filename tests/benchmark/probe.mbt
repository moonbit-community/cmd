///|
priv enum Measurement {
  Baseline
  Probe(Int32, Int32)
  Formal(SamplingPlan)
}

///|
fn measurement(
  mode : String,
  options : Map[String, String],
) -> Measurement raise {
  if mode != "probe" &&
    (options.contains("--probe-pairs") || options.contains("--window")) {
    fail("--probe-pairs and --window require probe")
  }
  match mode {
    "baseline" => Baseline
    "run" => Formal(sampling_plan())
    "probe" => {
      let count = @string.parse_int(
        options.get("--probe-pairs").unwrap_or(PANEL_PAIRS.to_string()),
      )
      guard count >= 3 && count <= FORMAL_PAIRS && count % 2 == 1 else {
        fail("probe pairs must be odd and in 3..\{FORMAL_PAIRS}")
      }
      let window = @string.parse_int(options.get("--window").unwrap_or("0"))
      guard window == 0 || window == 1 else {
        fail("probe window must be 0 or 1")
      }
      Probe(count, window)
    }
    _ => fail("unknown measurement mode: " + mode)
  }
}

///|
fn probe_summary(
  samples : Array[PairedSample],
  expected : Int32,
  correct : Bool,
) -> Json {
  let complete = correct &&
    samples.length() == expected &&
    expected >= 3 &&
    samples.all(pair => {
      finite_positive(pair.candidate_us) && finite_positive(pair.upstream_us)
    })
  if !complete {
    return {
      "complete": false,
      "stable": false,
      "passed": false,
      "pairs": samples.length(),
    }
  }
  let candidate = samples.map(pair => pair.candidate_us)
  let upstream = samples.map(pair => pair.upstream_us)
  let cm = median(candidate)
  let rm = median(upstream)
  let cd = median(candidate.map(value => (value - cm).abs())) / cm
  let rd = median(upstream.map(value => (value - rm).abs())) / rm
  let ratio = cm / rm
  let stable = cd <= MAD_LIMIT && rd <= MAD_LIMIT && finite_positive(ratio)
  {
    "complete": true,
    "stable": stable,
    "passed": stable,
    "pairs": samples.length(),
    "candidate_median_us": cm,
    "upstream_median_us": rm,
    "candidate_mad_fraction": cd,
    "upstream_mad_fraction": rd,
    "ratio": ratio,
    "scope": "one diagnostic window; separate window drift and no general acceptance",
  }
}

///|
fn benchmark_observers(workloads : Array[FunctionalWorkload]) -> Set[String] {
  let observers : Set[String] = Set([])
  if workloads.any(row => ["gzip", "gunzip", "zcat"].contains(row.command)) {
    observers.insert("gzip")
  }
  if workloads.any(row => row.other_source is Some(_)) {
    observers.insert("cut")
    observers.insert("sort")
  }
  if workloads.any(row => row.recipe == Some("real-patch-pair")) {
    observers.insert("diff")
  }
  if workloads.any(row => row.command == "xargs") {
    observers.insert("printf")
  }
  observers
}

///|
fn benchmark_references(rows : Array[FunctionalWorkload]) -> Set[String] {
  let names = benchmark_observers(rows)
  for row in rows {
    names.insert(row.command)
  }
  names
}

///|
async fn freeze_functional_artifacts(
  options : Map[String, String],
  inventory : Inventory,
  output : String,
) -> (Map[String, String], Array[(String, String)]) {
  let frozen = options.copy()
  let identities : Array[(String, String)] = []
  let workloads = inventory.rows
  let manifest = inventory.manifest
  @fs.mkdir(output + "/artifacts/policy", recursive=true)
  let paths = [
    options.get("--manifest").unwrap_or("tests/benchmark/real.json"),
    real_registry_path(real_text(real_field(manifest, "source_catalog"))),
    real_registry_path(real_text(real_field(manifest, "coverage_registry"))),
    real_registry_path(real_text(real_field(manifest, "case_corpus"))),
    "tests/cases/index.json",
    "tests/cases/manifest.json",
    "tests/benchmark/protection.json",
  ]
  for index, path in paths {
    identities.push((path, benchmark_file_sha256(path)))
    let target = output + "/artifacts/policy/" + index.to_string() + ".json"
    identities.push((target, freeze_benchmark_file(path, target)))
  }
  let references = benchmark_references(workloads)
  for key in ["--wasm-root", "--baseline-wasm-root"] {
    if options.get(key) is Some(root) {
      let dest = output +
        "/artifacts/" +
        (if key == "--wasm-root" { "candidate" } else { "baseline" })
      frozen[key] = freeze_wasm_root(root, dest, inventory.commands, identities)
    }
  }
  for key in ["--moonrun", "--oracle-bin"] {
    if options.get(key) is Some(source) {
      let dest = output +
        "/artifacts/" +
        (if key == "--moonrun" { "runtime" } else { "oracle" })
      @fs.mkdir(dest, recursive=true)
      if key == "--moonrun" {
        let target = dest +
          "/moonrun" +
          (if @async.platform is Windows { ".exe" } else { "" })
        identities.push(
          (target, freeze_benchmark_file(source, target, executable=true)),
        )
        frozen[key] = target
      } else {
        for command in references {
          let input = source +
            "/" +
            command +
            (if @async.platform is Windows { ".exe" } else { "" })
          let target = dest +
            "/" +
            command +
            (if @async.platform is Windows { ".exe" } else { "" })
          identities.push(
            (target, freeze_benchmark_file(input, target, executable=true)),
          )
        }
        frozen[key] = dest
      }
    }
  }
  if options.get("--correctness-driver") is Some(source) {
    let target = output +
      "/artifacts/correctness-driver" +
      (if @async.platform is Windows { ".exe" } else { "" })
    identities.push(
      (target, freeze_benchmark_file(source, target, executable=true)),
    )
    frozen["--correctness-driver"] = target
  }
  write_json(output + "/artifact-identities.json", Json(identities))
  (frozen, identities)
}
