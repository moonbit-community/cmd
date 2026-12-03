///|
priv struct MvOptions {
  no_copy : Bool
  no_clobber : Bool
  interactive : Bool
  no_target_directory : Bool
  verbose : Bool
  update : @fsops.UpdateMode
  backup : @fsops.BackupControl
  suffix : String
}

///|
priv enum MoveResult {
  Moved
  Skipped
  Declined
}

///|
#cfg(target="wasm")
fn unverified_windows_link_rename() -> Bool {
  @async.platform is Windows
}

///|
#cfg(target="native")
fn unverified_windows_link_rename() -> Bool {
  false
}

///|
fn normalized_args(
  args : ArrayView[String],
) -> Array[String] raise @cli.CliError {
  let result : Array[String] = []
  let mut options = true
  let mut value_next = false
  for arg in args {
    if value_next {
      result.push(arg)
      value_next = false
      continue
    }
    if options &&
      ["--update-mode", "--backup-control"].any(name => {
        arg == name || arg.has_prefix(name + "=")
      }) {
      raise @cli.CliError(
        kind=UnknownOption,
        option=arg,
        message="unknown option",
      )
    }
    if options && arg == "--" {
      options = false
      result.push(arg)
    } else if options && arg == "--update" {
      result.push("--update-mode=older")
    } else if options && arg.has_prefix("--update=") {
      result.push("--update-mode=" + arg[9:].to_owned())
    } else if options && arg == "--backup" {
      result.push("--backup-control=existing")
    } else if options && arg.has_prefix("--backup=") {
      result.push("--backup-control=" + arg[9:].to_owned())
    } else {
      result.push(arg)
    }
    if options {
      value_next = ["--suffix", "--target-directory"].contains(arg)
      if arg.has_prefix("-") && !arg.has_prefix("--") {
        for offset in 1..<arg.length() {
          if arg[offset] is ('S' | 't') {
            value_next = offset + 1 == arg.length()
            break
          }
        }
      }
    }
  }
  result
}

///|
async fn confirm_overwrite(target : String) -> Bool {
  @stdio.stderr.write("mv: overwrite '\{target}'? ")
  match @stdio.stdin.read_until("\n") {
    Some(answer) => answer.has_prefix("y") || answer.has_prefix("Y")
    None => false
  }
}

///|
async fn rename_move_entry(
  source : String,
  target : String,
  replace : Bool,
) -> Unit {
  @fs.rename(source, target, replace~)
}

///|
// Rollback stays cancellable because cancellation may follow a committed rename.
#warnings("-cancellable_defer")
async fn move_one(
  source : String,
  target : String,
  options : MvOptions,
  require_directory~ : Bool = false,
  rename~ : async (String, String, Bool) -> Unit = rename_move_entry,
  restore~ : async (String, String) -> Unit = @fsops.restore_backup,
) -> MoveResult {
  let source_kind = @fs.kind(source, follow_symlink=false)
  if require_directory && source_kind != Directory {
    raise @fsops.FsOpError("Not a directory")
  }
  if source_kind == Directory {
    @fsops.ensure_not_nested_destination(source, target)
  }
  let target_kind = @fsops.kind_if_exists(target)
  if options.no_clobber && target_kind is Some(_) {
    return Skipped
  }
  if unverified_windows_link_rename() &&
    (
      source_kind == SymLink ||
      (target_kind == Some(SymLink) && options.backup != @fsops.NoBackup)
    ) {
    if target_kind is Some(_) && target_kind != Some(Directory) {
      if options.update == @fsops.UpdateNone {
        return Skipped
      }
      if options.update == @fsops.UpdateNoneFail {
        raise @fsops.FsOpError("destination exists under update=none-fail")
      }
    }
    // Wasm imports rename from moonrun; upgrading the Native C implementation
    // does not establish that the host renames a reparse point itself.
    raise @fsops.FsOpError(
      "unsupported capability: Windows Wasm symlink/junction rename requires a verified host fix",
    )
  }
  if target_kind is Some(_) &&
    options.update != @fsops.UpdateNone &&
    options.update != @fsops.UpdateNoneFail {
    // Resolve parent aliases without following a final symlink entry.
    let source_entry = @fsops.destination_in(
      @fs.realpath(@fsops.dirname(source)),
      source,
    )
    let target_entry = @fsops.destination_in(
      @fs.realpath(@fsops.dirname(target)),
      target,
    )
    if source_entry == target_entry ||
      (
        source_kind == Regular &&
        target_kind == Some(Regular) &&
        @fs.realpath(source) == @fs.realpath(target)
      ) {
      raise @fsops.FsOpError("source and destination are the same file")
    }
  }
  if target_kind is Some(_) && target_kind != Some(Directory) {
    let source_time = @fsops.read_file_timestamp(
      source,
      ModificationTime,
      follow_symlink=false,
    )
    let target_time = @fsops.read_file_timestamp(
      target,
      ModificationTime,
      follow_symlink=false,
    )
    if source_time == target_time &&
      (
        options.update == @fsops.UpdateOlder ||
        (options.interactive && options.update == @fsops.UpdateAll)
      ) {
      // x exposes comparable Windows IDs only on NTFS and cannot identify the volume type.
      guard !(@async.platform is Windows) &&
        @identity.identity(source, follow_symlink=false) is Some(source_id) &&
        @identity.identity(target, follow_symlink=false) is Some(target_id) else {
        raise @fsops.FsOpError(
          "unsupported capability: file identity for equal-time interactive/update targets",
        )
      }
      if source_id == target_id && options.backup == @fsops.NoBackup {
        raise @fsops.FsOpError("source and destination are the same file")
      }
    }
    match
      @fsops.overwrite_decision(options.update, source_time, Some(target_time)) {
      SkipDestination => return Skipped
      RejectDestination =>
        raise @fsops.FsOpError("destination exists under update=none-fail")
      ReplaceDestination => ()
    }
    if options.interactive {
      if !confirm_overwrite(target) {
        return Declined
      }
    }
  }
  let backup = if target_kind is Some(_) && target_kind != Some(Directory) {
    @fsops.backup_destination(target, options.backup, suffix=options.suffix)
  } else {
    None
  }
  let mut failure_message = "move did not complete"
  let mut restore_on_failure = backup
  errdefer (if restore_on_failure is Some(path) {
    restore(target, path) catch {
      recovery => {
        let recovery_message = match recovery {
          @fsops.FsOpError(message) => message
          _ => recovery.to_string()
        }
        raise @fsops.FsOpError(
          "\{failure_message}; cannot restore '\{target}' from backup '\{path}': \{recovery_message}",
        )
      }
    }
  })
  let committed = try {
    rename(source, target, backup is None) catch {
      @os_error.OSError(_) as error if options.no_copy => {
        // GNU --no-copy leaves the backed-up entry at its backup name
        // when the final rename syscall fails.
        restore_on_failure = None
        raise error
      }
      error => raise error
    }
    if @fsops.kind_if_exists(source) is Some(_) {
      // POSIX rename of hard-link aliases succeeds without removing the source.
      // Verify the operation's postcondition; never infer identity from contents.
      raise @fsops.FsOpError(
        "rename left the source entry in place (possible same file)",
      )
    }
    Ok(())
  } catch {
    primary => Err(primary)
  }
  match committed {
    Ok(_) => ()
    Err(primary) => {
      failure_message = match primary {
        @fsops.FsOpError(message) => message
        _ => primary.to_string()
      }
      raise primary
    }
  }
  Moved
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args.length() == 1 && metadata_args[0] == "--version" {
    @stdio.stdout.write("mv \{MODULE_VERSION}\n")
    return
  }
  let parsed = @cli.parse(normalized_args(@env.args()[1:]), option_specs()) catch {
    @cli.CliError(option~, message~, ..) => {
      @stdio.stderr.write("mv: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.write(metadata_help())
    return
  }
  let (sources, destination) = @fsops.transfer_operands(
    "mv",
    parsed.operands,
    parsed.values("target-directory"),
    no_target_directory=parsed.contains("no-target-directory"),
  ) catch {
    @fsops.FsOpError(message) => {
      @stdio.stderr.write("mv: \{message}\n")
      @env.exit(1)
      return
    }
  }
  let update_text = match parsed.last_occurrence(["update", "update-mode"]) {
    Some("update") => "older"
    Some("update-mode") => parsed.last_value("update-mode").unwrap()
    _ => "all"
  }
  let update = @fsops.parse_update_mode(update_text) catch {
    @fsops.FsOpError(message) => {
      @stdio.stderr.write("mv: \{message}\n")
      @env.exit(1)
      return
    }
  }
  let backup_text = match parsed.last_occurrence(["backup", "backup-control"]) {
    Some("backup") => "existing"
    Some("backup-control") => parsed.last_value("backup-control").unwrap()
    _ => "none"
  }
  let backup = @fsops.parse_backup_control(backup_text) catch {
    @fsops.FsOpError(message) => {
      @stdio.stderr.write("mv: \{message}\n")
      @env.exit(1)
      return
    }
  }
  let options : MvOptions = {
    no_copy: parsed.contains("no-copy"),
    no_clobber: parsed.last_occurrence(["force", "interactive", "no-clobber"]) ==
    Some("no-clobber"),
    interactive: parsed.last_occurrence(["force", "interactive", "no-clobber"]) ==
    Some("interactive"),
    no_target_directory: parsed.contains("no-target-directory"),
    verbose: parsed.contains("verbose"),
    update,
    backup,
    suffix: parsed.last_value("suffix").unwrap_or(DEFAULT_SUFFIX),
  }
  if options.no_target_directory && sources.length() > 1 {
    @stdio.stderr.write("mv: -T cannot be used with multiple sources\n")
    @env.exit(1)
    return
  }
  let destination_kind : @fs.FileKind? = if parsed.contains("target-directory") {
    Some(Directory)
  } else {
    @fsops.kind_if_exists(destination) catch {
      err => {
        @stdio.stderr.write("mv: cannot inspect '\{destination}': \{err}\n")
        @env.exit(1)
        return
      }
    }
  }
  if sources.length() > 1 && destination_kind != Some(Directory) {
    @stdio.stderr.write(
      "mv: destination is not a directory: '\{destination}'\n",
    )
    @env.exit(1)
    return
  }
  let mut failed = false
  let into_directory = !options.no_target_directory &&
    destination_kind == Some(Directory)
  let strip = parsed.contains("strip-trailing-slashes")
  for operand in sources {
    let source = if strip {
      @fsops.strip_source_slashes(operand)
    } else {
      operand
    }
    let target = if into_directory {
      @fsops.destination_in(destination, source)
    } else {
      destination
    }
    // GNU's two-operand rename checks the original trailing slash when the destination is absent.
    let require_directory = !options.no_target_directory &&
      destination_kind is None &&
      source != operand
    let moved = move_one(source, target, options, require_directory~) catch {
      @fsops.FsOpError(message) => {
        @stdio.stderr.write(
          "mv: cannot move '\{source}' to '\{target}': \{message}\n",
        )
        failed = true
        continue
      }
      err => {
        @stdio.stderr.write(
          "mv: cannot move '\{source}' to '\{target}': \{err}\n",
        )
        failed = true
        continue
      }
    }
    if moved is Declined {
      failed = true
    }
    if moved is Moved && options.verbose {
      @stdio.stdout.write("renamed '\{source}' -> '\{target}'\n")
    }
  }
  if failed {
    @env.exit(1)
  }
}
