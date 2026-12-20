///|
fn scenario_failure(error : Error) -> (String, String, String) {
  match error {
    @harness.ScenarioCleanup(detail) => ("infra", "cleanup", detail)
    @harness.ScenarioInfrastructure(detail) =>
      ("infra", "infrastructure", detail)
    @harness.ReferenceTimeout =>
      ("infra", "timeout", "reference deadline expired")
    @harness.CandidateTimeout =>
      ("fail", "timeout", "scenario deadline expired")
    @os_error.OsError(_, ..) => ("infra", "infrastructure", error.to_string())
    _ => ("fail", "assertion", error.to_string())
  }
}

///|
fn scenario_observations(id : String) -> Array[String] {
  match id {
    "tee-default-pipe-boundary" | "tee-output-errors" =>
      ["status", "stderr", "file-content", "file-type"]
    "mktemp-option-effects" =>
      ["status", "stdout", "stderr", "file-content", "file-type", "file-mode"]
    "mktemp-option-effects-windows" =>
      ["status", "stdout", "stderr", "file-content", "file-type"]
    "diff-directory-devices-boundary" =>
      ["status", "stdout", "stderr", "file-type", "symlink-target"]
    "mv-windows-wasm-links-boundary" =>
      [
        "status", "stdout", "stderr", "file-content", "file-type", "symlink-target",
      ]
    _ => ["status", "stdout", "stderr", "file-content"]
  }
}

///|
pub async fn execute_scenario(
  fixture : @harness.Case,
  root : String,
  report_dir : String,
  oracle_image? : String,
) -> @harness.CaseReport {
  let start = @async.now()
  let verification = match fixture.id {
    "diff-directory-devices-boundary"
    | "tee-default-pipe-boundary"
    | "mv-windows-wasm-links-boundary" => "boundary"
    _ if oracle_image is Some(_) => "differential"
    _ => "contract"
  }
  let base = {
    ..@harness.suite_report(fixture.id, "wasm", start, []),
    command: fixture.command,
    verification,
    observations: [],
  }
  if !fixture.platform_applies() {
    return {
      ..base,
      result: "skip",
      stage: "platform",
      detail: "case applies only to: " +
      fixture.host_platforms.unwrap().join(", "),
    }
  }
  guard @harness.safe_relative_path(fixture.id) else { fail("unsafe case ID") }
  let evidence = report_dir + "/" + fixture.id
  @fs.mkdir(evidence, allow_existing=false) catch {
    error =>
      return {
        ..base,
        result: "infra",
        stage: "setup",
        detail: error.to_string(),
      }
  }
  // Exclude new macOS fixtures from indexing before any file can acquire an atime.
  let work = evidence +
    (if @async.platform is MacOS { "/work.noindex" } else { "/work" })
  let timeout_ms = fixture.timeout_ms.unwrap_or(
    if oracle_image is Some(_) {
      120000
    } else {
      15000
    },
  )
  let (result, stage, detail, retained) = try {
    @fs.mkdir(work)
    let completed = @async.with_timeout_opt(timeout_ms, () => {
      run_scenario(fixture, root, work, report_dir, oracle_image?)
    })
    guard completed is Some(retention) else { raise @harness.CandidateTimeout }
    let saved = @async.protect_from_cancel(() => {
      match retention {
        Keep => Some(@harness.compact_evidence(evidence))
        Discard => {
          @fs.remove(evidence, recursive=true)
          None
        }
      }
    }) catch {
      error => raise @harness.ScenarioCleanup(error.to_string())
    }
    ("pass", "complete", "", saved)
  } catch {
    error => {
      let (result, stage, detail) = scenario_failure(error)
      (result, stage, detail, Some(evidence))
    }
  }
  {
    ..base,
    result,
    stage,
    detail,
    duration_ms: @async.now() - start,
    observations: if result == "pass" {
      scenario_observations(fixture.id)
    } else {
      []
    },
    source_version: fixture.source_version.unwrap_or("workspace"),
    evidence: retained,
  }
}

///|
priv enum Retention {
  Keep
  Discard
}

///|
async fn run_scenario(
  fixture : @harness.Case,
  root : String,
  work : String,
  report_dir : String,
  oracle_image? : String,
) -> Retention {
  match fixture.id {
    "mv-no-copy-cross-device" => {
      mv_cross_device_scenario(root, work)
      return Keep
    }
    "grep-windows-text-modes"
    | "cat-windows-text-modes"
    | "diff-windows-text-modes"
    | "rg-windows-text-modes" => {
      windows_text_scenario(root, fixture.command, work)
      return Keep
    }
    "cksum-windows-checksum-modes"
    | "md5sum-windows-checksum-modes"
    | "sha1sum-windows-checksum-modes"
    | "sha256sum-windows-checksum-modes"
    | "sha512sum-windows-checksum-modes" => {
      windows_checksum_scenario(root, fixture.command, work)
      return Keep
    }
    "tty-linux-pty" => tty_pty(work, root)
    "tty-linux-full-output" => tty_full_output(work, root)
    "kill-linux-reference"
    | "tput-linux-reference"
    | "clear-linux-reference"
    | "uname-fields-linux-reference"
    | "id-fields-linux-reference"
    | "id-host-compat-all"
    | "id-host-compat-user"
    | "id-host-compat-group-name"
    | "id-host-compat-groups-zero"
    | "id-host-compat-abbreviated-user"
    | "fs-df-proc-host"
    | "ps-fields-linux-reference"
    | "uname-linux-reference"
    | "hostname-linux-reference"
    | "id-linux-reference"
    | "whoami-linux-reference"
    | "groups-linux-reference"
    | "uptime-linux-reference"
    | "free-linux-reference"
    | "free-linux-report-binary-low-commit"
    | "free-linux-report-human-high-commit"
    | "free-linux-report-human-decimal"
    | "free-linux-report-decimal-unit"
    | "free-linux-report-decimal-default"
    | "free-linux-report-large-units"
    | "free-linux-report-line"
    | "free-linux-report-line-human"
    | "free-linux-report-table-repeat"
    | "free-linux-report-line-repeat"
    | "free-linux-report-wrapped-count"
    | "ps-linux-reference"
    | "nproc-linux-reference" =>
      system_reference(work, root, fixture.command, fixture.args)
    "id-host-named-full"
    | "id-host-named-group-list"
    | "id-host-named-two-zero"
    | "groups-host-named-login"
    | "groups-host-named-repeated" =>
      named_account_reference(work, root, fixture.command, fixture.args)
    "upstream-uptime-boot-utc"
    | "upstream-uptime-boot-offset"
    | "upstream-uptime-boot-priority" =>
      system_reference(
        work,
        root,
        fixture.command,
        fixture.args,
        timezone?=fixture.environment.get("TZ"),
      )
    "free-linux-interval-cancellation" =>
      free_interval_cancellation(work, root, fixture.args)
    "serve-static" => serve_static_scenario(root, work, false)
    "serve-policy" => serve_static_scenario(root, work, true)
    "typst-artifacts" => typst_artifacts_scenario(root, work)
    "typst-watch" => typst_watch_scenario(root, work)
    "tee-output-errors" | "tee-default-pipe-boundary" =>
      tee_modes_scenario(
        root,
        work,
        fixture.id == "tee-default-pipe-boundary",
        oracle_image?,
      )
    "sh-interactive-session" => shell_interactive_scenario(root, work)
    "f31-sh-language-session" => shell_language_session_scenario(root, work)
    "f31-sh-merged-child" => shell_merged_child_scenario(root, work)
    "f31-sh-test-size-platform" =>
      shell_size_platform_scenario(
        root,
        work,
        report_dir + "/" + fixture.id + ".observations.json",
      )
    "f31-sh-test-size-posix" => shell_size_posix_scenario(root, work)
    "f31-sh-printf-state" => printf_state_scenario(root, work, oracle_image?)
    "f31-make-recursive-language" =>
      make_recursive_language_scenario(root, work)
    "f31-make-fifo" => make_fifo_scenario(root, work)
    "f31-make-gnu-jobserver" => {
      guard oracle_image is Some(image) else {
        raise @harness.ScenarioInfrastructure(
          "GNU jobserver scenario requires a sealed oracle",
        )
      }
      make_gnu_jobserver_scenario(root, work, image)
    }
    "make-ready-ack" => make_concurrency_scenario(root, work)
    "filesystem-fidelity" => filesystem_fidelity_scenario(root, work)
    "mktemp-option-effects" =>
      mktemp_options_scenario(root, work, true, oracle_image?)
    "mktemp-option-effects-windows" =>
      mktemp_options_scenario(root, work, false, oracle_image?)
    "diff-directory-devices-boundary" =>
      diff_directory_devices_boundary_scenario(root, work)
    "process-lifecycle" => process_lifecycle_scenario(root, work)
    "jqlog-open-stdin" =>
      open_stdin_output_scenario(
        root,
        work,
        "jqlog",
        [".items[]"],
        ["noise\n{\"items\":[]}\n{\"items\":[1", ",2]}\r\n"],
        "1\n2\n",
        "{\"items\":[3]}",
        b"3\n",
      )
    "upstream-jq-unbuffered-open-stdin" =>
      open_stdin_output_scenario(
        root,
        work,
        "jq",
        ["--unbuffered", "-c", ".[]"],
        ["[1,2]\n"],
        "1\n2\n",
        "[3]",
        b"3\n",
      )
    "upstream-split-unbuffered-open-stdin" =>
      open_stdin_output_scenario(
        root,
        work,
        "split",
        ["-u", "-t:", "-nr/1/2"],
        ["first"],
        "first",
        ":second:third",
        b":third",
      )
    "upstream-grep-flush-matches" =>
      open_stdin_output_scenario(
        root,
        work,
        "grep",
        ["--line-buffered", "-o", "hit"],
        ["hit-hit\n"],
        "hit\nhit\n",
        "hit\n",
        b"hit\n",
      )
    "upstream-grep-flush-context" =>
      open_stdin_output_scenario(
        root,
        work,
        "grep",
        ["--line-buffered", "-B1", "hit"],
        ["miss\nhit\n"],
        "miss\nhit\n",
        "no\nhit\n",
        b"no\nhit\n",
      )
    "yes-stream-lifecycle" =>
      yes_stream_lifecycle_scenario(root, work, oracle_image?)
    "compression-selectors" => compression_selectors_scenario(root, work)
    "gzip-synchronous-append" => gzip_synchronous_append(root, work)
    "upstream-gzip-rsync-repeated-1"
    | "upstream-gzip-rsync-repeated-6"
    | "upstream-gzip-rsync-repeated-9" =>
      gzip_rsyncable_short_member(fixture, root, work, oracle_image?)
    "gzip-rsyncable-edits" => gzip_rsyncable_edits(root, work, oracle_image?)
    "metadata-relations" =>
      metadata_scenario(
        root,
        work,
        report_dir + "/" + fixture.id + ".observations.json",
        oracle_image?,
      )
    "f29-mkdir-umasks" =>
      mkdir_umask_event(root, work, report_dir, fixture.id, oracle_image?)
    "f29-sparse-size" =>
      filesystem_sparse_scenario(
        root,
        work,
        report_dir + "/" + fixture.id + ".observations.json",
        oracle_image?,
      )
    "f29-find-size-unreadable" | "f29-test-size-unreadable" =>
      filesystem_unreadable_scenario(
        root,
        work,
        report_dir + "/" + fixture.id + ".observations.json",
        fixture.command,
        oracle_image?,
      )
    "f29-special-kinds" =>
      filesystem_special_scenario(
        root,
        work,
        report_dir + "/" + fixture.id + ".observations.json",
        oracle_image?,
      )
    "f29-windows-metadata" =>
      filesystem_windows_scenario(
        root,
        work,
        report_dir + "/" + fixture.id + ".observations.json",
      )
    "f29-subsecond-order" =>
      filesystem_precision_scenario(
        root,
        work,
        report_dir + "/" + fixture.id + ".observations.json",
        oracle_image?,
      )
    "f29-directory-size" =>
      filesystem_directory_size_scenario(
        root,
        work,
        report_dir + "/" + fixture.id + ".observations.json",
      )
    "f29-time-references" =>
      filesystem_time_scenario(
        root,
        work,
        report_dir + "/" + fixture.id + ".observations.json",
        oracle_image?,
      )
    "f29-predicate-errors" =>
      filesystem_error_scenario(
        root,
        work,
        report_dir + "/" + fixture.id + ".observations.json",
        oracle_image?,
      )
    "rg-type-listing" => type_listing_scenario(root, work)
    "sort-live-spill" => sort_spill_scenario(root, work)
    "rm-root-guard" => removal_guard_scenario(root, work)
    "rm-replaced-file" => rm_replacement_scenario(root, work)
    id if id.has_prefix("upstream-chmod-protect-root-") =>
      chmod_root_guard(fixture, root, work, oracle_image?)
    id if id.has_prefix("upstream-chmod-links-edge-") =>
      chmod_link_traversal(fixture, root, work, oracle_image?)
    "upstream-xargs-terminal-stdin" => xargs_tty_scenario(root, work)
    "xargs-verbose-argv" => xargs_verbose_scenario(root, work)
    "timeout-child-lifecycle" => timeout_command_scenario(root, work)
    "csplit-fragment-retention" => csplit_retention_scenario(root, work)
    "network-deadline-effects" => network_deadlines_scenario(root, work)
    "network-retry-effects" => network_retries_scenario(root, work)
    "network-refusal-recovery" => refused_retry_scenario(root, work)
    "network-option-effects" => network_options_scenario(root, work)
    "tail-follow-interval" => follow_interval_scenario(root, work)
    "tail-name-rotation" => {
      @filesystem.check_tail_rotation(
        @harness.command_program(),
        @harness.command_args(root, "tail", []),
        work,
      )
      if oracle_image is Some(image) {
        @filesystem.check_helper_oracle(
          work + "/oracle",
          image,
          mode="tail-rotation",
          command="tail",
        )
      }
    }
    "wc-regular-stdin-count-width" => wc_stdin_width(root, work)
    "head-shared-regular-stdin" => head_shared_stdin(root, work)
    "grep-limit-context-shared-stdin" => grep_shared_stdin(root, work)
    "upstream-sed-shared-pipe" => sed_shared_pipe(root, work)
    "rg-implicit-regular-and-device" => rg_implicit_inputs(root, work)
    "stream-failure-prefixes" => failure_prefix_scenario(root, work)
    id if id.has_prefix("upstream-wc-debug-") ||
      id.has_prefix("upstream-cksum-debug-") =>
      acceleration_backend(fixture, root, work, oracle_image?)
    id if id.has_prefix("ls-hyperlink-output-") =>
      ls_hyperlink_output(fixture, work, root, oracle_image?)
    "ls-link-facets" => link_dereference_scenario(root, work)
    id if id.has_prefix("network-") => {
      @network.run(id, workspace_network_executor(root), work, oracle_image?)
      return Keep
    }
    "mv-windows-wasm-links-boundary" => @filesystem.check_windows_mv(root, work)
    _ =>
      raise @harness.ScenarioInfrastructure("unknown scenario: " + fixture.id)
  }
  Discard
}
