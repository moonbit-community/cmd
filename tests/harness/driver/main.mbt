///|
fn usage() -> String {
  "Usage: cmd-test-runner --manifest FILE [--suite functional|metadata|compat|contract|policy|oracle|stress|scenarios|all] [--published-manifest FILE] [--moonx PATH] [--wasm-root DIR] [--oracle-image IMAGE] [--oracle-profile FILE] [--command NAME] [--case ID] [--list] [--report-dir DIR] [--jobs N] [--validate-only]\n       cmd-test-runner --seal-oracle sha256:IMAGE-ID [--oracle-profile FILE]"
}

///|
async fn main {
  run_driver() catch {
    error => {
      @stdio.stderr.text.write("infrastructure: " + error.to_string() + "\n")
      @env.exit(1)
    }
  }
}

///|
async fn run_driver() -> Unit {
  let raw = @env.args()[1:]
  if @env.get_env_var("CMD_RG_PREPROCESSOR") is Some(mode) {
    run_rg_preprocessor(mode, raw)
    return
  }
  if raw.get(0) == Some("--metadata-observer") {
    metadata_observer(raw[1:])
    return
  }
  if raw.get(0) == Some("--option-test-helper") {
    if raw[1:] is ["tee-modes", program, work] {
      @filesystem.check_tee_modes(program, [], work)
      return
    }
    if raw[1:] is ["tail-rotation", program, work] {
      // Match the candidate's polling contract for alias replacement. Linux
      // inotify can miss an append through the new name of the same inode.
      @filesystem.check_tail_rotation(program, ["---disable-inotify"], work)
      return
    }
    let status = @harness.run_option_child(raw[1:])
    if status != 0 {
      @env.exit(status)
    }
    return
  }
  let oracle_options = @harness.parse_oracle_options(@env.args()[1:]) catch {
    error => {
      @stdio.stderr.text.write(error.to_string() + "\n" + usage() + "\n")
      @env.exit(2)
      return
    }
  }
  let (args, oracle_selection) = expand_oracle_selection(
    oracle_options.arguments,
  )
  if args.get(0) == Some("--test-helper") {
    @scenarios.run_test_helper(args[1:])
    return
  }
  if args.get(0) == Some("--http-fixture-server") {
    @harness.run_http_fixture_process()
    return
  }
  let project_root = workspace_root()
  if args is ["--select-oracle", base, head, output] {
    select_oracle_changes(project_root, base, head, output)
    return
  }
  let registry_path = workspace_path(project_root, "tests/cases/index.json")
  let canonical_corpus_path = workspace_path(
    project_root, "tests/cases/manifest.json",
  )
  let expected_oracle_profile_path = workspace_path(
    project_root, "tests/fixtures/oracle/profile.json",
  )
  let oracle_profile_path = if oracle_options.profile_path ==
    "tests/fixtures/oracle/profile.json" {
    expected_oracle_profile_path
  } else {
    workspace_input(project_root, oracle_options.profile_path)
  }
  let http_fixture_directory = workspace_path(
    project_root, "tests/fixtures/http",
  )
  if oracle_options.seal_digest is Some(digest) {
    @harness.seal_oracle_profile(
      oracle_profile_path,
      digest,
      expected_profile_path=expected_oracle_profile_path,
    )
    return
  }
  let options = parse_driver_options(args, project_root, canonical_corpus_path)
  let published = options.published_manifest
  let manifest_path = if published is Some(_) {
    canonical_corpus_path
  } else {
    workspace_input(project_root, options.manifest_path)
  }
  let wasm_root = workspace_input(project_root, options.wasm_root)
  let mut report_dir = workspace_output(options.report_dir)
  let mut oracle_image = options.oracle_image
  let suites = options.suites
  let jobs = if published is Some(_) { 1 } else { options.jobs }
  let backend = "wasm"
  let (manifest, selected, required_oracle_profiles, coordinates) = try {
    let registry = @catalog.load(registry_path)
    let manifest : Manifest = @json.from_json(
      @json.parse(@fs.read_text(manifest_path)),
    )
    let eligible = if published is Some(_) {
      Map::from_iter(
        registry.release_commands.iter().map(row => (row.name, row.releasable)),
      )
    } else {
      Map([])
    }
    let all = match published {
      Some(path) =>
        load_published_cases(
          workspace_input(project_root, path),
          canonical_corpus_path,
          eligible,
        )
      None => @harness.load_cases(manifest_path)
    }
    let owners = if published is None && manifest_path == canonical_corpus_path {
      @catalog.validate(registry, workspace_cases=all)
    } else {
      @catalog.validate(registry)
    }
    let manifest = { ..manifest, cases: all, }
    if published is None {
      validate_case_inputs(project_root, all)
      @harness.validate_local_assertions(
        all,
        registry.entries
        .filter(row => row.implementation == "stateful-scenario")
        .map(row => {
          row.behavior_id
          .strip_prefix("scenario:")
          .map(StringView::to_owned)
          .unwrap_or(row.case_id)
        }),
      )
    }
    let failures = validate_manifest(manifest)
    if !failures.is_empty() {
      fail(failures.join("\n"))
    }
    let selected = if oracle_selection is Some(selection) {
      checked_oracle_cases(selection, all, registry)
    } else {
      let extra = [..registered_cohort_cases(owners), ..metadata_cases()]
      let available = [..all]
      for fixture in extra {
        if published is None || eligible.get(fixture.command) == Some(true) {
          available.push(fixture)
        }
      }
      @harness.select_cases(available, options.commands, options.ids).filter(item => {
        case_in_suites(item, suites)
      })
    }
    if selected.is_empty() {
      fail("empty selection for requested suites")
    }
    let coordinates = if published is Some(_) {
      published_coordinates(selected, eligible, read_version=name => {
        @harness.module_version(project_root, name)
      })
    } else {
      Map([])
    }
    (manifest, selected, oracle_profiles(selected, owners), coordinates)
  } catch {
    error => {
      @stdio.stderr.text.write(error.to_string() + "\n")
      @env.exit(2)
      return
    }
  }
  @harness.configure_commands(
    coordinates,
    if published is Some(_) {
      options.moonx
    } else {
      "moonrun"
    },
  )
  if options.list {
    for fixture in selected {
      let level = fixture.comparison.unwrap_or("differential")
      println("\{fixture.id}\t\{fixture.command}\t\{level}")
    }
    return
  }
  if options.validate_only {
    println(
      "Manifest valid: \{manifest.commands.length()} commands, \{selected.length()} selected cases",
    )
    return
  }
  let bin_root = @fs.realpath(wasm_root) catch { _ => wasm_root }
  @fs.mkdir(report_dir, recursive=true, allow_existing=true)
  report_dir = @fs.realpath(report_dir)
  for
    file in [
      "selected-cases.json", "run.json", "summary.jsonl", "summary.md", "stages.json",
      "resolved-coordinates.json",
    ] {
    if @fs.exists(report_dir + "/" + file) {
      fail(
        "choose a fresh report directory; preserve previous definitions/results",
      )
    }
  }
  let definition_text = (
      {
        "schema": 1,
        "cases": ToJson::to_json(selected),
        "metadata_contracts": @harness.metadata_contract_snapshot(selected),
        "prepared_at_ms": @async.now(),
      } : Json).stringify(indent=2) +
    "\n"
  @fs.write_text(
    report_dir + "/selected-cases.json",
    definition_text,
    create_mode=CreateNew,
  )
  if published is Some(_) {
    @fs.write_text(
      report_dir + "/resolved-coordinates.json",
      Json(coordinates).stringify(indent=2) + "\n",
      create_mode=CreateNew,
    )
  }
  let run_started = @async.now()
  let reports : Array[@harness.CaseReport] = []
  let stage_durations : Map[String, Int64] = Map([])
  if published is Some(_) {
    let ready = prime_published_commands(
      coordinates,
      reports,
      wasm_retries=if @env.get_env_var("CMD_WAIT_FOR_WASM") == Some("1") {
        30
      } else {
        0
      },
    )
    stage_durations["published-resolution"] = @async.now() - run_started
    if !ready {
      // No case started, so a missing result for each case would obscure the
      // one failed coordinate. The availability report still fails the run.
      finish_run(report_dir, stage_durations, reports)
      return
    }
  }
  retain_execution_failure(reports, backend, run_started, () => {
    let shared = shared_metadata_contracts(selected, suites)
    let shared_ids : Set[String] = Set([])
    for _, peers in shared {
      for fixture in peers {
        shared_ids.insert(fixture.id)
      }
    }
    for suite in suites {
      let started = @async.now()
      match suite {
        "metadata" =>
          for
            fixture in selected.filter(item => {
              item.comparison == Some("metadata")
            }) {
            for
              row in metadata_reports(
                fixture.command,
                bin_root,
                backend,
                report_dir,
                shared.get(fixture.command).unwrap_or([]),
              ) {
              @harness.append_report(reports, row)
            }
          }
        "compat" | "stress" | "policy" =>
          for fixture in selected.filter(item => item.comparison == Some(suite)) {
            @harness.append_report(
              reports,
              @scenarios.execute_cohort(
                fixture, bin_root, backend, project_root, wasm_root,
              ),
            )
          }
        "contract" => {
          let cases = selected.filter(item => {
            case_in_suites(item, ["contract"]) &&
            !shared_ids.contains(item.id) &&
            !(suites.contains("oracle") && case_in_suites(item, ["oracle"]))
          })
          if cases.is_empty() {
            continue
          }
          with_network_fixtures(cases, http_fixture_directory, (
            base,
            https_base,
          ) => {
            @harness.with_fixture_timestamps(cases, set_times => {
              run_scheduled_tasks(cases, jobs, item => {
                let transformed = match https_base {
                  Some(url) =>
                    {
                      ..item,
                      args: item.args.map(arg => {
                        arg.replace_all(old="${HTTPS_BASE}", new=url)
                      }),
                    }
                  None => item
                }
                @harness.append_report(
                  reports,
                  @harness.execute_contract(
                    transformed,
                    bin_root,
                    report_dir,
                    http_base?=base,
                    set_times~,
                  ),
                )
              })
            })
          })
        }
        "oracle" => {
          let oracle_identity = @harness.verify_oracle_image(
            oracle_image,
            profile_path=oracle_profile_path,
            expected_profile_path=expected_oracle_profile_path,
            required_profile_ids=required_oracle_profiles,
          ) catch {
            error => {
              for
                fixture in selected.filter(item => {
                  case_in_suites(item, ["oracle"])
                }) {
                let base = @harness.suite_report(
                  fixture.id,
                  backend,
                  @async.now(),
                  [],
                )
                let report = {
                  ..base,
                  command: fixture.command,
                  result: "infra",
                  verification: if fixture.expected_rejection is Some(_) {
                    "boundary"
                  } else {
                    "differential"
                  },
                  stage: "oracle-preflight",
                  detail: error.to_string(),
                  observations: [],
                  missing_observations: @harness.contract_observations(fixture),
                }
                @harness.append_report(reports, report)
              }
              continue
            }
          }
          oracle_image = oracle_identity.digest
          println(
            "oracle identity: \{oracle_identity.profile_id}@\{oracle_identity.digest}",
          )
          @harness.with_oracle_workers(report_dir, oracle_image, 2, () => {
            let docker_user = @harness.docker_user()
            run_scenario_batch(
              selected.filter(item => {
                case_in_suites(item, ["oracle"]) &&
                [Some("scenario"), Some("oracle-scenario")].contains(
                  item.comparison,
                )
              }),
              reports,
              jobs.min(2),
              fixture => {
                @scenarios.execute_scenario(
                  fixture,
                  bin_root,
                  report_dir,
                  oracle_image~,
                )
              },
            )
            let selected = selected.filter(item => {
              case_in_suites(item, ["oracle"]) &&
              ![Some("scenario"), Some("oracle-scenario")].contains(
                item.comparison,
              )
            })
            if selected.is_empty() {
              return
            }
            with_network_fixtures(selected, http_fixture_directory, (
              http,
              https,
            ) => {
              let http_base = http.unwrap_or("")
              let https_base = https.unwrap_or("")
              run_scheduled_tasks(selected, jobs.min(2), fixture => {
                let begin = @async.now()
                let (verdict, receipt) = if fixture.platform_applies() {
                  run_case(
                    fixture, bin_root, oracle_image, http_base, https_base, report_dir,
                    docker_user,
                  ) catch {
                    error =>
                      (
                        Infrastructure("infrastructure: " + error.to_string()),
                        None,
                      )
                  }
                } else {
                  (Excluded, None)
                }
                @harness.append_report(
                  reports,
                  oracle_case_report(
                    fixture, verdict, receipt, backend, begin, oracle_identity, report_dir,
                  ),
                )
              })
            })
          })
        }
        _ => {
          let cases = selected.filter(item => {
            item.comparison == Some("scenario") &&
            !(suites.contains("oracle") && case_in_suites(item, ["oracle"]))
          })
          run_scenario_batch(cases, reports, jobs, fixture => {
            @scenarios.execute_scenario(fixture, bin_root, report_dir)
          })
        }
      }
      stage_durations[suite] = @async.now() - started
    }
  })
  let integrity_errors = @harness.result_integrity_errors(selected, reports)
  if !integrity_errors.is_empty() {
    @harness.append_report(
      reports,
      runner_failure(
        "result-integrity",
        "result-integrity",
        backend,
        run_started,
        integrity_errors.join("; "),
      ),
    )
  }
  finish_run(report_dir, stage_durations, reports)
}

///|
async fn finish_run(
  report_dir : String,
  stage_durations : Map[String, Int64],
  reports : Array[@harness.CaseReport],
) -> Unit {
  @fs.write_text(
    report_dir + "/stages.json",
    ToJson::to_json(stage_durations).stringify(indent=2) + "\n",
    create_mode=CreateNew,
  )
  @harness.write_reports(report_dir, reports)
  println(
    "semantic passes: \{reports.iter().filter(item => item.semantic_pass()).count()}; report: \{report_dir}",
  )
  if reports.any(item => item.result == "fail" || item.result == "infra") {
    @env.exit(1)
  }
}

///|
// A declared differential route must be complete even when this host runs
// only its independent local assertions. Oracle execution remains separate.
fn oracle_profiles(
  selected : Array[@harness.Case],
  owners : Map[String, @catalog.RegistryEntry],
) -> Array[String] raise Failure {
  let profiles : Set[String] = Set([])
  for fixture in selected {
    if owners.get(fixture.id) is Some(entry) &&
      entry.is_case() &&
      entry.command == fixture.command &&
      entry.oracle_profile != "" {
      profiles.insert(entry.oracle_profile)
    } else if case_in_suites(fixture, ["oracle"]) {
      fail(fixture.id + ": differential requires a registered oracle profile")
    }
  }
  profiles.iter().collect()
}
