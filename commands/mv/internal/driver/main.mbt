///|
priv struct MvOptions {
  no_copy : Bool
  exchange : Bool
  no_clobber : Bool
  interactive : Bool
  no_target_directory : Bool
  verbose : Bool
  update : @fsops.UpdateMode
  backup : @fsops.BackupControl
  suffix : String
}

///|
priv suberror MoveDiagnostic {
  MoveDiagnostic(String)
}

///|
fn same_file(source : String, target : String) -> MoveDiagnostic {
  MoveDiagnostic(
    @quoting.shell_name(source, force=true) +
    " and " +
    @quoting.shell_name(target, force=true) +
    " are the same file",
  )
}

///|
priv enum MoveResult {
  Moved(String?)
  Skipped
  Declined
  NotReplaced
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
async fn confirm_overwrite(target : String) -> Bool {
  @stdio.stderr.write(
    "mv: overwrite " + @quoting.shell_name(target, force=true) + "? ",
  )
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
  moved_targets? : Map[String, @identity.FileIdentity?],
  rename~ : async (String, String, Bool) -> Unit = rename_move_entry,
  restore~ : async (String, String) -> Unit = @fsops.restore_backup,
) -> MoveResult {
  let source_kind = @fs.kind(source, follow_symlink=false) catch {
    error =>
      raise MoveDiagnostic(
        "cannot stat " +
        @quoting.shell_name(source, force=true) +
        ": " +
        @pathresolve.error_text(error),
      )
  }
  if require_directory && source_kind != Directory {
    raise @fsops.FsOpError("Not a directory")
  }
  let target_kind = @fsops.kind_if_exists(target) catch {
    error =>
      raise MoveDiagnostic(
        "cannot stat " +
        @quoting.shell_name(target, force=true) +
        ": " +
        @pathresolve.error_text(error),
      )
  }
  async fn check_moved(path : String, kind : @fs.FileKind) -> Unit {
    guard moved_targets is Some(targets) && !targets.is_empty() else { return }
    // All operands share one destination directory. Resolve alternate spellings
    // on case-insensitive filesystems without following a final symlink.
    let name = @fsops.basename(path)
    let key = if targets.contains(name) || kind == SymLink {
      name
    } else {
      @fsops.basename(@fs.realpath(path))
    }
    if targets.get(key) is Some(previous) &&
      @identity.identity(path, follow_symlink=false) == previous {
      raise MoveDiagnostic(
        "will not overwrite just-created " +
        @quoting.shell_name(path, force=true) +
        " with " +
        @quoting.shell_name(source, force=true),
      )
    }
  }
  if target_kind is Some(kind) {
    if options.no_clobber || options.update == @fsops.UpdateNone {
      return Skipped
    }
    if options.update == @fsops.UpdateNoneFail {
      return NotReplaced
    }
    check_moved(target, kind)
  }
  if source_kind == Directory && !options.exchange {
    @fsops.ensure_not_nested_destination(source, target)
  }
  if !options.exchange &&
    unverified_windows_link_rename() &&
    (
      source_kind == SymLink ||
      (target_kind == Some(SymLink) && options.backup != @fsops.NoBackup)
    ) {
    // Wasm imports rename from moonrun; upgrading the Native C implementation
    // does not establish that the host renames a reparse point itself.
    raise @fsops.FsOpError(
      "unsupported capability: Windows Wasm symlink/junction rename requires a verified host fix",
    )
  }
  let source_id = if moved_targets is Some(_) ||
    (target_kind is Some(_) && !(@async.platform is Windows)) {
    @identity.identity(source, follow_symlink=false)
  } else {
    None
  }
  let same_identity = if target_kind is Some(_) &&
    !(@async.platform is Windows) &&
    source_id is Some(source_id) &&
    @identity.identity(target, follow_symlink=false) is Some(target_id) {
    Some(source_id == target_id)
  } else {
    None
  }
  if target_kind is Some(_) {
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
      ) ||
      (same_identity == Some(true) && options.backup == @fsops.NoBackup) {
      raise same_file(source, target)
    }
  }
  if target_kind is Some(_) &&
    (
      (options.update == @fsops.UpdateOlder && source_kind != Directory) ||
      options.interactive
    ) {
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
    if source_time == target_time && same_identity is None {
      // Windows identities are comparable only on NTFS, which the public API cannot verify.
      raise @fsops.FsOpError(
        "unsupported capability: file identity for equal-time interactive/update targets",
      )
    }
    if source_kind != Directory &&
      @fsops.overwrite_decision(options.update, source_time, Some(target_time))
      is SkipDestination {
      return Skipped
    }
    if options.interactive {
      if !confirm_overwrite(target) {
        return Declined
      }
    }
  }
  if options.exchange {
    // The pinned GNU build leaves its initial rename errno at -1 for a missing target.
    let reason = if target_kind is None {
      "Unknown error -1"
    } else {
      "unsupported capability: atomic exchange of filesystem entries"
    }
    raise MoveDiagnostic(
      "cannot exchange " +
      @quoting.shell_name(source, force=true) +
      " and " +
      @quoting.shell_name(target, force=true) +
      ": " +
      reason,
    )
  }
  let backup = if target_kind is Some(_) && target_kind != Some(Directory) {
    @fsops.backup_destination(target, options.backup, suffix=options.suffix, before_replace=path => {
      guard @fsops.kind_if_exists(path) is Some(kind) else { return }
      check_moved(path, kind)
      if !@fsops.distinct_entries(source, path) {
        raise MoveDiagnostic(
          "backing up " +
          @quoting.shell_name(target, force=true) +
          " might destroy source;  " +
          @quoting.shell_name(source, force=true) +
          " not moved",
        )
      }
    })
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
  if moved_targets is Some(targets) {
    targets[@fsops.basename(target)] = source_id
  }
  Moved(backup)
}

///|
pub async fn run_main() -> Unit {
  let (parsed, update) = @fsops.parse_transfer_options(
    "mv",
    @env.args()[1:],
    option_specs(),
  ) catch {
    @fsops.FsOpError(message) => {
      @stdio.stderr.write("mv: " + message + "\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.write("mv \{MODULE_VERSION}\n")
    return
  }
  let no_clobber = parsed.last_occurrence(["force", "interactive", "no-clobber"]) ==
    Some("no-clobber")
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
  let destination_kind : @fs.FileKind? = if sources.length() > 1 ||
    parsed.contains("target-directory") {
    Some(Directory)
  } else {
    @fsops.transfer_destination_kind(
      destination,
      follow_directory_link=!parsed.contains("no-target-directory"),
    ) catch {
      @os_error.OSError(_) as error if error.is_ENOTDIR() => None
      error => {
        @stdio.stderr.write(
          "mv: cannot inspect " +
          @quoting.shell_name(destination, force=true) +
          ": " +
          @pathresolve.error_text(error) +
          "\n",
        )
        @env.exit(1)
        return
      }
    }
  }
  let backup = @fsops.transfer_backup("mv", parsed, update, no_clobber~) catch {
    @fsops.FsOpError(message) => {
      @stdio.stderr.write("mv: " + message + "\n")
      @env.exit(1)
      return
    }
  }
  let suffix = parsed
    .last_value("suffix")
    .unwrap_or_else(() => {
      @env.get_env_var("SIMPLE_BACKUP_SUFFIX").unwrap_or(DEFAULT_SUFFIX)
    })
  let options : MvOptions = {
    no_copy: parsed.contains("no-copy"),
    exchange: parsed.contains("exchange"),
    no_clobber,
    interactive: parsed.last_occurrence(["force", "interactive", "no-clobber"]) ==
    Some("interactive"),
    no_target_directory: parsed.contains("no-target-directory"),
    verbose: parsed.contains("verbose") || parsed.contains("debug"),
    update,
    backup,
    suffix: if suffix == "" ||
      suffix.contains("/") ||
      (@async.platform is Windows && suffix.contains("\\")) {
      DEFAULT_SUFFIX
    } else {
      suffix
    },
  }
  let mut failed = false
  let into_directory = !options.no_target_directory &&
    destination_kind == Some(Directory)
  let strip = parsed.contains("strip-trailing-slashes")
  let moved_targets = if sources.length() > 1 && backup != @fsops.NumberedBackup {
    Some(Map([]))
  } else {
    None
  }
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
    let moved = move_one(
      source,
      target,
      options,
      require_directory~,
      moved_targets?,
    ) catch {
      MoveDiagnostic(message) => {
        @stdio.stderr.write("mv: " + message + "\n")
        failed = true
        continue
      }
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
    match moved {
      Moved(backup) if options.verbose => {
        let detail = match backup {
          Some(path) =>
            " (backup: " + @quoting.shell_name(path, force=true) + ")"
          None => ""
        }
        @stdio.stdout.write(
          "renamed " +
          @quoting.shell_name(source, force=true) +
          " -> " +
          @quoting.shell_name(target, force=true) +
          detail +
          "\n",
        )
      }
      Skipped | Declined as decision => {
        if decision is Declined {
          failed = true
        }
        if parsed.contains("debug") {
          @stdio.stdout.write(
            "skipped " + @quoting.shell_name(target, force=true) + "\n",
          )
        }
      }
      NotReplaced => {
        @stdio.stderr.write(
          "mv: not replacing " + @quoting.shell_name(target, force=true) + "\n",
        )
        failed = true
      }
      _ => ()
    }
  }
  if failed {
    @env.exit(1)
  }
}
