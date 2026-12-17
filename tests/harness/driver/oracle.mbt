///|
fn first_byte_difference(left : Bytes, right : Bytes) -> String {
  let shared = left.length().min(right.length())
  for index = 0; index < shared; index = index + 1 {
    if left[index] != right[index] {
      return "first byte differs at \{index}: candidate=\{left[index]} oracle=\{right[index]}"
    }
  }
  if left.length() != right.length() {
    "length differs after \{shared} equal bytes: candidate=\{left.length()} oracle=\{right.length()}"
  } else {
    "no byte difference"
  }
}

///|
async fn run_external_https_fixture(args : ArrayView[String]) -> Int32 {
  guard args.length() == 4 else { return 2 }
  let output = @process.redirect_to_file(args[3])
  @process.run(
    "openssl",
    [
      "s_server",
      "-accept",
      "127.0.0.1:0",
      "-cert",
      args[1],
      "-key",
      args[2],
      "-www",
    ],
    stdout=output,
    stderr=output,
    no_console_window=true,
  )
}

///|
fn unexpected_oracle_transport_status(status : Int32, expected : Int32) -> Bool {
  [125, 126, 127].contains(status) && status != expected
}

///|
async fn run_case(
  fixture : OracleCase,
  bin_root : String,
  oracle_image : String,
  http_base : String,
  https_base : String,
  report_dir : String,
  docker_user : String,
) -> (OracleVerdict, @harness.LocalContractReceipt?) {
  guard @harness.safe_relative_path(fixture.id) else { fail("unsafe case ID") }
  let root = report_dir + "/" + fixture.id
  @fs.mkdir(root)
  let candidate_root = root + "/candidate"
  let oracle_root = root + "/oracle"
  @fs.mkdir(candidate_root)
  @fs.mkdir(oracle_root)
  @harness.prepare_fixture(
    candidate_root,
    fixture,
    reference_root=oracle_root,
    http_base~,
  )
  let stdin = fixture.input(root=candidate_root, http_base~)
  let environment = controlled_environment(
    @harness.expand_environment(fixture.environment, candidate_root, http_base~),
  )
  let args = if https_base.is_empty() {
    fixture.args
  } else {
    fixture.args.map(arg => arg.replace_all(old="${HTTPS_BASE}", new=https_base))
  }
  let candidate_before = if fixture.expected_rejection is Some(_) ||
    fixture.expected_files
    .unwrap_or([])
    .any(file => file.unchanged == Some(true)) {
    snapshot(
      candidate_root,
      observe=@harness.contract_observations(fixture),
      baseline=true,
      preserve_identity=true,
    )
  } else {
    []
  }
  let assertion_fixture = @harness.resolve_runtime_contract(
    fixture,
    candidate_root,
    http_base~,
  )
  let candidate_run = @harness.run_with_deadline(
    @harness.command_program(),
    @harness.command_args(
      bin_root,
      fixture.command,
      @harness.expand_args(args, candidate_root, http_base~),
    ),
    fixture.timeout_ms.unwrap_or(15000),
    stdin~,
    cwd=fixture.working_directory(candidate_root),
    extra_env=environment,
  ) catch {
    err =>
      return (
        Infrastructure("\{fixture.id}: candidate failed to start: \{err}"),
        None,
      )
  }
  let candidate = candidate_run.output
  @fs.write_file(root + "/candidate.stdout.bin", candidate.stdout)
  @fs.write_file(root + "/candidate.stderr.bin", candidate.stderr)
  if candidate_run.cleanup_error is Some(error) {
    return (CleanupFailed(error), None)
  }
  if candidate_run.timed_out {
    return (CandidateTimeout, None)
  }
  let contract_check = check_oracle_candidate_contract(
    fixture, assertion_fixture, candidate, candidate_root, candidate_before, http_base,
  )
  let failures = contract_check.failures
  let receipt = contract_check.local_contract
  let docker_args = [
    "run",
    "--user",
    docker_user,
    "--rm",
    "-i",
    "--network",
    if @harness.is_network_case(fixture) {
      "host"
    } else {
      "none"
    },
    "--read-only",
    "--tmpfs",
    "/tmp:rw,nosuid,nodev,size=64m",
    "-v",
    oracle_root + ":" + oracle_root + ":rw",
    "-w",
    fixture.working_directory(oracle_root),
  ]
  if @harness.option_child_required(fixture) {
    let helper = @harness.option_child_path()
    docker_args.append(["-v", helper + ":" + helper + ":ro"])
  }
  let oracle_environment = controlled_environment(
    @harness.expand_environment(fixture.environment, oracle_root, http_base~),
  )
  for name, value in oracle_environment {
    if name != "PATH" {
      docker_args.push("-e")
      docker_args.push(name + "=" + value)
    }
  }
  docker_args.push("-e")
  docker_args.push("PATH=/oracle/bin")
  docker_args.push(oracle_image)
  docker_args.push(fixture.command)
  docker_args.append(@harness.expand_args(args, oracle_root, http_base~))
  let oracle_run = @harness.run_oracle_with_deadline(
    "docker",
    docker_args,
    fixture.timeout_ms.unwrap_or(120000),
    evidence_dir=root + "/oracle.lifecycle",
    stdin=fixture.input(root=oracle_root, http_base~),
    inherit_env=true,
  ) catch {
    err =>
      return (
        OracleUnavailable("\{fixture.id}: oracle failed to start: \{err}"),
        receipt,
      )
  }
  let oracle = oracle_run.output
  @fs.write_file(root + "/oracle.stdout.bin", oracle.stdout)
  @fs.write_file(root + "/oracle.stderr.bin", oracle.stderr)
  if oracle_run.cleanup_error is Some(error) {
    return (CleanupFailed(error), receipt)
  }
  if oracle_run.timed_out {
    return (OracleTimeout, receipt)
  }
  if unexpected_oracle_transport_status(oracle.status, fixture.expected_status) {
    return (
      OracleUnavailable(
        "infrastructure: oracle unavailable, Docker status \{oracle.status}",
      ),
      receipt,
    )
  }
  if oracle.status != fixture.expected_status {
    failures.push(
      "\{fixture.id}: oracle status \{oracle.status}, expected \{fixture.expected_status}",
    )
  }
  if fixture.expected_rejection is Some(reason) {
    if candidate.status == 0 ||
      !@harness.contains_bytes(candidate.stderr, reason) {
      failures.push(
        "\{fixture.id}: expected explicit rejection containing '\{reason}'",
      )
    }
    if candidate.stdout != b"" {
      failures.push("rejected operation wrote stdout")
    }
    if !snapshots_equal(
        candidate_before,
        snapshot(
          candidate_root,
          observe=@harness.contract_observations(fixture),
          preserve_identity=true,
        ),
      ) {
      failures.push("\{fixture.id}: unsupported operation changed its fixture")
    }
  } else {
    if receipt is None && candidate.status != fixture.expected_status {
      failures.push(
        "\{fixture.id}: candidate status \{candidate.status}, expected \{fixture.expected_status}",
      )
    }
    compare_oracle_streams(
      fixture, candidate, oracle, candidate_root, oracle_root, failures,
    )
    compare_oracle_files(
      fixture,
      contract_check.files,
      candidate_root,
      oracle_root,
      failures,
    )
  }
  if failures.is_empty() {
    @fs.rmdir(root, recursive=true) catch {
      error => return (CleanupFailed(error.to_string()), receipt)
    }
  }
  (Compared(failures), receipt)
}

///|
fn compare_oracle_streams(
  fixture : OracleCase,
  candidate : @harness.RunResult,
  oracle : @harness.RunResult,
  candidate_root : String,
  oracle_root : String,
  failures : Array[String],
) -> Unit {
  for
    (name, actual, reference) in [
      ("stdout", candidate.stdout, oracle.stdout),
      ("stderr", candidate.stderr, oracle.stderr),
    ] {
    let left = normalize_text(
      actual,
      name,
      fixture.normalizations,
      candidate_root,
    )
    let right = normalize_text(
      reference,
      name,
      fixture.normalizations,
      oracle_root,
    )
    if name == "stderr" &&
      fixture.diagnostic_reason is Some(_) &&
      fixture.expected_stderr_contains is Some(first) {
      for
        fragment in [
          first,
          ..fixture.expected_stderr_contains_all.unwrap_or([]),
        ] {
        if !@harness.contains_bytes(left, fragment) ||
          !@harness.contains_bytes(right, fragment) {
          failures.push(
            fixture.id + ": stderr missing required fragment: " + fragment,
          )
        }
      }
    } else if left != right {
      failures.push(
        fixture.id +
        ": " +
        name +
        " mismatch; " +
        first_byte_difference(left, right),
      )
    }
  }
}

///|
async fn compare_oracle_files(
  fixture : OracleCase,
  checked_files : Array[@harness.SnapshotEntry]?,
  candidate_root : String,
  oracle_root : String,
  failures : Array[String],
) -> Unit {
  let unreadable_inputs = fixture.files
    .filter(file => file.readable == Some(false))
    .map(file => file.path)
  let dimensions = fixture.observe.unwrap_or([]).copy()
  if !unreadable_inputs.is_empty() && !dimensions.contains("mode") {
    dimensions.push("mode")
  }
  let archive_outputs = fixture.expected_files
    .unwrap_or([])
    .filter(file => file.archive_members is Some(_))
    .map(file => file.path)
  let tar_record_outputs = fixture.expected_files
    .unwrap_or([])
    .filter(file => file.tar_records is Some(_))
    .map(file => file.path)
  async fn observe_tree(root : String) -> Array[@harness.SnapshotEntry] {
    snapshot(
      root,
      observe=dimensions,
      unreadable_inputs~,
      archive_outputs~,
      tar_record_outputs~,
    )
  }
  let candidate_files = match checked_files {
    Some(entries) => entries
    None => observe_tree(candidate_root)
  }
  let oracle_files = observe_tree(oracle_root)
  if !snapshots_equal(candidate_files, oracle_files) {
    failures.push(
      "\{fixture.id}: filesystem mismatch\n  candidate=" +
      repr(candidate_files) +
      "\n  oracle=" +
      repr(oracle_files),
    )
  }
}
