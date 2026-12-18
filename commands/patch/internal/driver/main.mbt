///|
const REWRITE_ERROR : String = "rewriting an existing file requires public source mode metadata; use --dry-run or --output=-"

///|
fn stripped(name : String, count : Int32?) -> String raise @hunks.PatchError {
  if count == Some(0) && name.has_prefix("/") {
    raise @hunks.PatchError("absolute paths in patch headers are not supported")
  }
  guard @hunks.strip_components(name, count) is Some(selected) else {
    raise @hunks.PatchError("file name has too few components for --strip")
  }
  if selected
    .split("/")
    .any(part => part == "." || part == ".." || part.contains("\\")) {
    raise @hunks.PatchError("unsafe file name in patch header")
  }
  selected
}

///|
fn switch_message(reverse : Bool) -> String {
  if reverse {
    "Ignoring -R.\n"
  } else {
    "Assuming -R.\n"
  }
}

///|
fn skip_message(reverse : Bool, forward : Bool, quiet : Bool) -> String {
  if forward {
    return "Skipping patch.\n"
  }
  // Match the default answers when there is no interactive terminal.
  (if reverse { "Ignore -R?" } else { "Assume -R?" }) +
  " [n] \nApply anyway? [n] \n" +
  (if quiet { "" } else { "Skipping patch.\n" })
}

///|
async fn install_side_file(
  path : String,
  data : Bytes,
  permission~ : Int32,
  replace~ : Bool,
) -> @fs.File {
  let temporary = @tempio.Directory::new(
    prefix=".patch-",
    parent=Some(@fsops.dirname(path)),
  )
  defer temporary.close()
  let staged = temporary.path() + "/output"
  let file = @fs.open(
    staged,
    mode=WriteOnly,
    create_mode=CreateNew,
    permission~,
  )
  errdefer file.close()
  file.write(data)
  @fs.rename(staged, path, replace~)
  file
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let parsed = @args.parse(args, option_specs())
  if parsed.contains("help") {
    @stdio.stdout.write(metadata_help())
    return 0
  }
  if parsed.contains("version") {
    @stdio.stdout.write("patch \{MODULE_VERSION}\n")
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
  let fuzz = @string.parse_int(
    parsed.last_value("fuzz").unwrap_or(DEFAULT_FUZZ),
  ) catch {
    _ => raise @hunks.PatchError("invalid fuzz factor")
  }
  if fuzz < 0 {
    raise @hunks.PatchError("invalid fuzz factor")
  }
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
  let strip = match parsed.last_value("strip") {
    Some(value) => {
      let n = @string.parse_int(value) catch {
        _ => raise @hunks.PatchError("invalid strip count")
      }
      if n < 0 {
        raise @hunks.PatchError("invalid strip count")
      }
      Some(n)
    }
    None => None
  }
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
    @stdio.stdin.read_all().binary()
  } else {
    @fs.read_file(@fsops.path_in(directory, input)).binary()
  }
  let explicit : String? = if parsed.operands.is_empty() {
    None
  } else {
    Some(parsed.operands[0])
  }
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
  let verbosity = parsed.last_occurrence(["quiet", "verbose"])
  let quiet = verbosity == Some("quiet")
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
  let targets : Array[(String, String, @hunks.Operation)?] = []
  // Validate names and the supported writeback profile before any patch writes.
  for patch in patches {
    let old_name = if reverse { patch.new_name } else { patch.old_name }
    let new_name = if reverse { patch.old_name } else { patch.new_name }
    let operation : @hunks.Operation = match (old_name, new_name) {
      ("/dev/null", "/dev/null") =>
        raise @hunks.PatchError("both patch file names are /dev/null")
      ("/dev/null", _) => Create
      (_, "/dev/null") => Delete
      _ => Modify
    }
    if explicit is None && old_name.is_empty() {
      if format != Some(Normal) {
        raise @hunks.PatchError(
          "**** Only garbage was found in the patch input.",
        )
      }
      targets.push(None)
      continue
    }
    if write_back && operation == Modify && !remove_empty {
      raise @hunks.PatchError(REWRITE_ERROR)
    }
    let label = match explicit {
      Some(path) => path
      None =>
        stripped(if operation == Create { new_name } else { old_name }, strip)
    }
    let path = if directory == "." {
      label
    } else {
      @fsops.path_in(directory, label)
    }
    targets.push(Some((label, path, operation)))
    if !stdout {
      let kind = @fsops.kind_if_exists(path)
      if kind is Some(Regular) && read_only != "ignore" && !@fs.can_write(path) {
        let message = "File \{label} is read-only"
        if read_only == "fail" {
          raise @hunks.PatchError(message)
        }
        @stdio.stderr.write("patch: warning: \{message}\n")
      }
      if kind is Some(kind) && kind != @fs.FileKind::Regular {
        raise @hunks.PatchError("output is not a regular file: '\{path}'")
      }
    }
  }
  let mut failed = false
  let diagnostic = if stdout { @stdio.stderr } else { @stdio.stdout }
  let reject_outputs : Map[String, @fs.File] = Map([])
  defer (for file in reject_outputs.values() {
    file.close()
  })
  for index, patch in patches {
    let count = patch.hunks.length()
    let total = "\{count} hunk" + (if count == 1 { "" } else { "s" })
    if patch.stripped_cr && !quiet {
      diagnostic.write(
        "(Stripping trailing CRs from patch; use --binary to disable.)\n",
      )
    }
    guard targets[index] is Some((label, path, requested)) else {
      if !quiet {
        diagnostic.write(
          "can't find file to patch at input line \{patch.preamble.length() + 1}\n",
        )
        if !patch.preamble.is_empty() {
          diagnostic.write(
            "The text leading up to this was:\n--------------------------\n",
          )
          for line in patch.preamble {
            diagnostic.write("|")
            diagnostic.write(line)
            diagnostic.write("\n")
          }
          diagnostic.write("--------------------------\n")
        }
      }
      if batch || force {
        diagnostic.write("No file to patch.  Skipping patch.\n")
      } else {
        diagnostic.write("File to patch: \nSkip this patch? [y] \n")
        if !quiet {
          diagnostic.write("Skipping patch.\n")
        }
      }
      diagnostic.write("\{count} out of \{total} ignored\n")
      failed = true
      continue
    }
    let kind = @fsops.kind_if_exists(path)
    let conflict = (requested == Create && kind == Some(@fs.FileKind::Regular)) ||
      (requested == Delete && kind is None)
    if conflict {
      diagnostic.write(
        "The next patch" +
        (if reverse { ", when reversed," } else { "" }) +
        " would " +
        (if requested == Create { "create" } else { "delete" }) +
        " the file \{label},\nwhich " +
        (if requested == Create { "already exists" } else { "does not exist" }) +
        "!  ",
      )
      if forward || (!batch && !force) {
        diagnostic.write(skip_message(reverse, forward, quiet))
        diagnostic.write("\{count} out of \{total} ignored\n")
        failed = true
        continue
      }
      diagnostic.write(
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
      Some(Regular) => @fs.read_file(path).binary()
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
      ignore_whitespace=parsed.contains("ignore-whitespace"),
      ifdef?=parsed.last_value("ifdef"),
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
      diagnostic.write(
        (if dry_run { "checking file " } else { "patching file " }) +
        (if stdout { "- (read from " + display + ")" } else { display }) +
        "\n",
      )
    }
    if result.direction != Requested {
      diagnostic.write(
        if reverse {
          "Unreversed patch detected!  "
        } else {
          "Reversed (or previously applied) patch detected!  "
        },
      )
      diagnostic.write(
        if skipped {
          skip_message(reverse, forward, quiet)
        } else {
          switch_message(reverse)
        },
      )
    }
    let actual_reverse = if result.direction == Opposite {
      !initial_reverse
    } else {
      initial_reverse
    }
    let mut rejected = 0
    let mut mismatch = result.direction == Opposite
    for number, outcome in result.results {
      match outcome {
        Rejected(position~, different_endings~, ..) => {
          rejected += 1
          if !quiet && !skipped {
            let reason = if different_endings {
              " (different line endings)"
            } else {
              ""
            }
            diagnostic.write(
              "Hunk #\{number + 1} FAILED at \{position}\{reason}.\n",
            )
          }
        }
        Applied(position~, offset~, fuzz~) =>
          if offset != 0 || fuzz != 0 || verbosity == Some("verbose") {
            mismatch = mismatch || offset != 0 || fuzz != 0
            if quiet {
              continue
            }
            diagnostic.write("Hunk #\{number + 1} succeeded at \{position}")
            if fuzz != 0 {
              diagnostic.write(" with fuzz \{fuzz}")
            }
            if offset != 0 {
              diagnostic.write(
                " (offset \{offset} line" +
                (if offset == 1 { "" } else { "s" }) +
                ")",
              )
            }
            diagnostic.write(".\n")
          }
      }
    }
    let explicit_reject = parsed.last_value("reject-file")
    let reject_name = explicit_reject.unwrap_or(
      parsed.last_value("output").unwrap_or(label) + ".rej",
    )
    let reject_path = @fsops.path_in(directory, reject_name)
    if rejected > 0 {
      failed = true
      if !dry_run &&
        reject_name != "-" &&
        !reject_outputs.contains(reject_path) &&
        @fsops.kind_if_exists(reject_path) is Some(existing) {
        if explicit_reject is Some(_) {
          raise @hunks.PatchError(
            "existing --reject-file requires no-follow truncation; choose a new --reject-file",
          )
        }
        if existing != Regular && existing != SymLink {
          raise @hunks.PatchError(
            "unsupported reject file type: '\{reject_name}'",
          )
        }
      }
      let status = if skipped { "ignored" } else { "FAILED" }
      diagnostic.write("\{rejected} out of \{total} \{status}")
      if !dry_run && reject_name != "-" {
        diagnostic.write(" -- saving rejects to file \{reject_name}")
      }
      diagnostic.write("\n")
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
          @fs.mkdir(parent, recursive=true, allow_exist=true, permission=0o777)
        }
        @fs.write_file(
          path,
          result.data,
          create_mode=CreateNew,
          permission=0o666,
        )
      }
    }
    if !dry_run && rejected > 0 && reject_name != "-" {
      let data = @hunks.reject_bytes(
        patch,
        result.results,
        actual_reverse,
        format?=reject_format,
        strip?,
      )
      match reject_outputs.get(reject_path) {
        Some(file) => file.write(data)
        None if explicit_reject is Some(_) => {
          let file = @fs.open(
            reject_path,
            mode=WriteOnly,
            create_mode=CreateNew,
            permission=0o666,
          )
          reject_outputs[reject_path] = file
          file.write(data)
        }
        None =>
          reject_outputs[reject_path] = install_side_file(
            reject_path,
            data,
            permission=0o666,
            replace=true,
          )
      }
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
      @stdio.stderr.write("patch: \{message}\n")
      2
    }
    @args.CliError::CliError(option~, message~, ..) => {
      @stdio.stderr.write("patch: \{message}: '\{option}'\n")
      2
    }
    err => {
      @stdio.stderr.write("patch: \{err}\n")
      2
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
