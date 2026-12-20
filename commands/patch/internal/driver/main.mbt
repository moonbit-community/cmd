///|
fn nonnegative(text : String, name : String) -> Int32 raise @hunks.PatchError {
  let n = @string.parse_int(text) catch { _ => -1 }
  if n < 0 {
    raise @hunks.PatchError("invalid " + name)
  }
  n
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let parsed = @args.parse(args, option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return 0
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("patch \{MODULE_VERSION}\n")
    return 0
  }
  if parsed.contains("ed") || parsed.contains("merge") {
    raise @hunks.PatchError("ed scripts and conflict merging are unavailable")
  }
  if parsed.last_value("get") is Some(value) && value != "0" {
    raise @hunks.PatchError("version control retrieval is unavailable")
  }
  let read_only = parsed.last_value("read-only").unwrap_or("ignore")
  guard read_only is ("ignore" | "warn" | "fail") else {
    raise @hunks.PatchError("invalid read-only policy: " + read_only)
  }
  let style = parsed.last_value("quoting-style").unwrap_or("literal")
  guard @quoting.Style::parse(style) is Some(quoting) else {
    raise @hunks.PatchError("invalid quoting style: " + style)
  }
  if parsed.operands.length() > 2 {
    raise @hunks.PatchError("too many operands")
  }
  let fuzz = nonnegative(
    parsed.last_value("fuzz").unwrap_or(DEFAULT_FUZZ),
    "fuzz factor",
  )
  let stdout = parsed.last_value("output") == Some("-")
  if parsed.contains("output") && !stdout {
    raise @hunks.PatchError(
      "named output requires public source mode metadata; use --output=-",
    )
  }
  let format : @hunks.Format? = match
    parsed.last_occurrence(["unified", "context", "normal"]) {
    Some("unified") => Some(Unified)
    Some("context") => Some(Context)
    Some("normal") => Some(Normal)
    _ => None
  }
  let reject_format : @hunks.Format? = match
    parsed.last_value("reject-format") {
    Some("unified") => Some(Unified)
    Some("context") => Some(Context)
    None => None
    _ => raise @hunks.PatchError("Try 'patch --help' for more information.")
  }
  let strip = parsed
    .last_value("strip")
    .map(value => nonnegative(value, "strip count"))
  if parsed.operands.length() == 2 && parsed.contains("input") {
    raise @hunks.PatchError("patch file specified twice")
  }
  let input = parsed
    .last_value("input")
    .unwrap_or(
      if parsed.operands.length() == 2 {
        parsed.operands[1]
      } else {
        "-"
      },
    )
  let directory = parsed.last_value("directory").unwrap_or(DEFAULT_DIRECTORY)
  let data = if input == "-" {
    @stdio.stdin.read_all()
  } else {
    @fs.read_binary(@fsops.path_in(directory, input))
  }
  let explicit = parsed.operands.get(0)
  let patches = @hunks.parse_patch(
    data,
    format?,
    binary=parsed.contains("binary"),
    explicit_target=explicit is Some(_),
  )
  if patches.length() > 1 && explicit is Some(_) {
    raise @hunks.PatchError(
      "an explicit target or output requires a single file patch",
    )
  }
  let reverse = parsed.contains("reverse")
  let dry_run = parsed.contains("dry-run")
  let verbosity : Verbosity = match
    parsed.last_occurrence(["quiet", "verbose"]) {
    Some("quiet") => Quiet
    Some(_) => Verbose
    None => Normal
  }
  let quiet = verbosity == Quiet
  let forward = parsed.contains("forward")
  let force = parsed.contains("force")
  let batch = parsed.contains("batch")
  let remove_empty = parsed.contains("remove-empty-files")
  let write_back = !dry_run && !stdout
  if write_back && (parsed.contains("set-time") || parsed.contains("set-utc")) {
    raise @hunks.PatchError("setting output timestamps is unavailable")
  }
  let posix = parsed.contains("posix") ||
    @env.get_env_var("POSIXLY_CORRECT") is Some(_)
  let always_backup = parsed.contains("backup")
  let on_mismatch = match
    parsed.last_occurrence(["backup-if-mismatch", "no-backup-if-mismatch"]) {
    None => !posix
    Some(name) => name == "backup-if-mismatch"
  }
  let backup = if write_back && (always_backup || on_mismatch) {
    @fsops.backup_control(
      if parsed.contains("version-control") {
        parsed.last_value("version-control")
      } else {
        @env.get_env_var("PATCH_VERSION_CONTROL")
      },
    )
  } else {
    @fsops.NoBackup
  }
  let prefix = parsed.last_value("prefix").unwrap_or("")
  let basename_prefix = parsed.last_value("basename-prefix").unwrap_or("")
  let custom = prefix != "" || basename_prefix != ""
  let suffix = match parsed.last_value("suffix") {
    Some(s) => s
    None if custom => ""
    None =>
      match @env.get_env_var("SIMPLE_BACKUP_SUFFIX") {
        Some(value) if !value.is_empty() => value
        _ => ".orig"
      }
  }
  if !custom && suffix == "" {
    raise @hunks.PatchError("empty backup suffix")
  }
  let plan = plan_targets(
    patches,
    explicit,
    format,
    directory,
    strip,
    reverse~,
    write_back~,
    remove_empty~,
    stdout~,
    read_only~,
  )
  let explicit_reject = parsed.last_value("reject-file")
  let ignore_whitespace = parsed.contains("ignore-whitespace")
  let ifdef = parsed.last_value("ifdef")
  let mut failed = false
  let diagnostic = if stdout { @stdio.stderr } else { @stdio.stdout }
  let reject_outputs : Map[String, @fs.File] = Map([])
  defer (for file in reject_outputs.values() {
    file.close()
  })
  for (patch, target) in plan {
    let count = patch.hunks.length()
    let total = "\{count} hunk" + (if count == 1 { "" } else { "s" })
    if patch.stripped_cr && !quiet {
      diagnostic.text.write(
        "(Stripping trailing CRs from patch; use --binary to disable.)\n",
      )
    }
    guard target is Some({ label, path, operation: requested, }) else {
      report_missing_target(
        diagnostic,
        patch.preamble,
        quiet~,
        automatic=batch || force,
      )
      diagnostic.text.write("\{count} out of \{total} ignored\n")
      failed = true
      continue
    }
    let kind = @fsops.kind_if_exists(path)
    let conflict = (requested == Create && kind == Some(@fs.FileKind::Regular)) ||
      (requested == Delete && kind is None)
    if conflict {
      diagnostic.text.write(
        "The next patch" +
        (if reverse { ", when reversed," } else { "" }) +
        " would " +
        (if requested == Create { "create" } else { "delete" }) +
        " the file \{label},\nwhich " +
        (if requested == Create { "already exists" } else { "does not exist" }) +
        "!  ",
      )
      if forward || (!batch && !force) {
        diagnostic.text.write(skip_message(reverse, forward, quiet))
        diagnostic.text.write("\{count} out of \{total} ignored\n")
        failed = true
        continue
      }
      diagnostic.text.write(
        if force {
          "Applying it anyway.\n"
        } else {
          switch_message(reverse)
        },
      )
    }
    let switched = conflict && !force
    let initial_reverse = if switched { !reverse } else { reverse }
    let operation = if switched { requested.opposite() } else { requested }
    let original = match kind {
      None if operation == Create || conflict => b""
      Some(Regular) => @fs.read_binary(path)
      _ => raise @hunks.PatchError("input is not a regular file: '\{label}'")
    }
    let policy : @hunks.ReversePolicy = if force || switched {
      Fixed
    } else if batch && !forward {
      AutoReverse
    } else {
      SkipReversed
    }
    let result = @hunks.apply_hunks(
      original,
      patch.hunks,
      initial_reverse,
      fuzz,
      operation~,
      policy~,
      ignore_whitespace~,
      ifdef?,
    )
    let skipped = result.direction == Skipped
    let delete = result.data.is_empty() &&
      ((operation == Delete && !posix) || remove_empty)
    if write_back &&
      !skipped &&
      kind is Some(_) &&
      !delete &&
      result.data != original {
      raise @hunks.PatchError(REWRITE_ERROR)
    }
    if !quiet {
      let display = @utf8.decode(quoting.quote(@utf8.encode(label)))
      diagnostic.text.write(
        (if dry_run { "checking file " } else { "patching file " }) +
        (if stdout { "- (read from " + display + ")" } else { display }) +
        "\n",
      )
    }
    if result.direction != Requested {
      diagnostic.text.write(
        if reverse {
          "Unreversed patch detected!  "
        } else {
          "Reversed (or previously applied) patch detected!  "
        },
      )
      diagnostic.text.write(
        if skipped {
          skip_message(reverse, forward, quiet)
        } else {
          switch_message(reverse)
        },
      )
    }
    let (rejected, mismatch) = report_hunks(diagnostic, result, verbosity)
    let mut reject : RejectFile? = None
    if rejected > 0 {
      failed = true
      let reject_name = explicit_reject.unwrap_or(
        (if stdout { "-" } else { label }) + ".rej",
      )
      if !dry_run && reject_name != "-" {
        reject = Some(
          prepare_reject(
            reject_outputs,
            @fsops.path_in(directory, reject_name),
            reject_name,
            explicit=explicit_reject is Some(_),
          ),
        )
      }
      let status = if skipped { "ignored" } else { "FAILED" }
      diagnostic.text.write("\{rejected} out of \{total} \{status}")
      if reject is Some(_) {
        diagnostic.text.write(" -- saving rejects to file \{reject_name}")
      }
      diagnostic.text.write("\n")
    }
    if stdout {
      @stdio.stdout.write(result.data)
    } else if write_back && !skipped {
      let backup_path = if custom {
        let name = @fsops.basename(label)
        let relative = prefix +
          label[:label.length() - name.length()].to_owned() +
          basename_prefix +
          name
        @fsops.path_in(directory, relative)
      } else {
        path
      }
      if kind is Some(Regular) &&
        (always_backup || rejected > 0 || mismatch) &&
        @fsops.select_backup(backup_path, backup, suffix~) is Some(target) {
        // The original mode is unavailable, so keep the backup private.
        install_side_file(
          target.path,
          original,
          permission=0o600,
          replace=target.replace && !custom && !parsed.contains("suffix"),
        ).close()
      }
      if delete {
        if rejected == 0 && kind is Some(_) {
          @fs.remove(path)
        }
      } else if operation == Create && kind is None {
        let parent = @fsops.dirname(path)
        if parent != "." {
          @fs.mkdir(
            parent,
            recursive=true,
            allow_existing=true,
            permission=0o777,
          )
        }
        @fs.write_binary(
          path,
          result.data,
          create_mode=CreateNew,
          permission=0o666,
        )
      }
    }
    if reject is Some(file) {
      let data = @hunks.reject_bytes(
        patch,
        result.results,
        initial_reverse != (result.direction == Opposite),
        format?=reject_format,
        strip?,
      )
      file.write(reject_outputs, data)
    }
  }
  if failed {
    1
  } else {
    0
  }
}

///|
pub async fn run_main() -> Unit {
  let status = run(@env.args()[1:]) catch {
    @hunks.PatchError(message) => {
      @stdio.stderr.text.write("patch: \{message}\n")
      2
    }
    @args.CliError::CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("patch: \{message}: '\{option}'\n")
      2
    }
    err => {
      @stdio.stderr.text.write("patch: \{err}\n")
      2
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
