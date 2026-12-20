///|
priv enum Overwrite {
  Refuse
  Ask
  Force
}

///|
priv struct LnOptions {
  overwrite : Overwrite
  relative : Bool
  verbose : Bool
  backup : @fsops.BackupControl
  suffix : String
}

///|
fn normalized_args(
  args : ArrayView[String],
) -> Array[String] raise @args.CliError {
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
      (arg == "--backup-control" || arg.has_prefix("--backup-control=")) {
      raise CliError(kind=UnknownOption, option=arg, message="unknown option")
    }
    if options && arg == "--" {
      options = false
      result.push(arg)
    } else if options && arg == "--backup" {
      result.push("-b")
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
async fn relative_target(target : String, link_path : String) -> String {
  let resolved = @pathresolve.resolve_path(target, Missing, false) catch {
    @pathresolve.ReadlinkBoundary(path) =>
      raise @fsops.FsOpError(
        "unresolved symbolic-link target requires readlink: '" + path + "'",
      )
    error => raise error
  }
  let parent = @fs.realpath(@fsops.dirname(link_path))
  @pathresolve.relative_path(resolved, parent)
}

///|
async fn confirm_overwrite(path : String) -> Bool {
  @stdio.stderr.text.write("ln: replace '\{path}'? ")
  match @stdio.stdin.text.read_until("\n") {
    Some(answer) => answer.has_prefix("y") || answer.has_prefix("Y")
    None => false
  }
}

///|
async fn symlink_entry(link_path : String, target : String) -> Unit {
  @fs.symlink(link_path, target~)
}

///|
async fn create_symlink(
  link_path : String,
  target : String,
  backup_path : String?,
  create~ : async (String, String) -> Unit = symlink_entry,
  restore~ : async (String, String) -> Unit = @fsops.restore_backup,
) -> Unit {
  create(link_path, target) catch {
    primary if backup_path is Some(backup) => {
      restore(link_path, backup) catch {
        recovery =>
          raise @fsops.recovery_error(link_path, backup, primary, recovery)
      }
      raise primary
    }
    error => raise error
  }
}

///|
async fn create_link(
  target : String,
  link_path : String,
  options : LnOptions,
) -> Bool {
  let existing = @fsops.kind_if_exists(link_path)
  if existing == Some(Directory) {
    raise @fsops.FsOpError("refusing to replace directory: '\{link_path}'")
  }
  if existing is Some(_) {
    if options.overwrite is Ask && !confirm_overwrite(link_path) {
      return false
    }
    if options.backup is NoBackup && options.overwrite is Refuse {
      raise @fsops.FsOpError("destination exists: '\{link_path}'")
    }
  }
  let actual_target = if options.relative {
    relative_target(target, link_path)
  } else {
    target
  }
  let backup_path = if existing is Some(_) {
    let backup = @fsops.backup_destination(
      link_path,
      options.backup,
      suffix=options.suffix,
    )
    if backup is None {
      @fsops.remove_path(link_path, false)
    }
    backup
  } else {
    None
  }
  create_symlink(link_path, actual_target, backup_path)
  if options.verbose {
    @stdio.stdout.text.write("'\{link_path}' -> '\{actual_target}'\n")
  }
  true
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args.length() == 1 && metadata_args[0] == "--version" {
    @stdio.stdout.text.write("ln \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(normalized_args(metadata_args), option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("ln: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if !parsed.contains("symbolic") {
    @stdio.stderr.text.write(
      "ln: hard links are unavailable in the portable filesystem API; use -s\n",
    )
    @env.exit(1)
    return
  }
  if !@platform.symbolic_link_creation_supported() {
    @stdio.stderr.text.write("ln: unsupported capability: symbolic links\n")
    @env.exit(1)
    return
  }
  let operands = parsed.operands
  let target_directory = parsed.last_value("target-directory")
  let backup = if parsed.contains("backup") ||
    parsed.contains("backup-control") ||
    parsed.contains("suffix") {
    @fsops.backup_control(parsed.last_value("backup-control")) catch {
      @fsops.FsOpError(message) => {
        @stdio.stderr.text.write(
          "ln: \{message}\nTry 'ln --help' for more information.\n",
        )
        @env.exit(1)
        return
      }
    }
  } else {
    @fsops.NoBackup
  }
  let no_target_directory = parsed.contains("no-target-directory")
  let options : LnOptions = {
    overwrite: match parsed.last_occurrence(["force", "interactive"]) {
      Some("force") => Force
      Some("interactive") => Ask
      _ => Refuse
    },
    relative: parsed.contains("relative"),
    verbose: parsed.contains("verbose"),
    backup,
    suffix: parsed
    .last_value("suffix")
    .unwrap_or_else(() => {
      @env.get_env_var("SIMPLE_BACKUP_SUFFIX").unwrap_or(DEFAULT_SUFFIX)
    }),
  }
  let (targets, destination) = match target_directory {
    Some(directory) => {
      if operands.is_empty() {
        @stdio.stderr.text.write("ln: missing operand\n")
        @env.exit(1)
        return
      }
      if no_target_directory {
        @stdio.stderr.text.write("ln: -t cannot be combined with -T\n")
        @env.exit(1)
        return
      }
      (operands[:], directory)
    }
    None => {
      guard operands is [_, .., destination] else {
        @stdio.stderr.text.write("ln: missing operand\n")
        @env.exit(1)
        return
      }
      (operands[:operands.length() - 1], destination)
    }
  }
  let kind = @fsops.transfer_destination_kind(
    destination,
    follow_directory_link=!no_target_directory &&
      !parsed.contains("no-dereference"),
  ) catch {
    err => {
      @stdio.stderr.text.write("ln: cannot inspect '\{destination}': \{err}\n")
      @env.exit(1)
      return
    }
  }
  let destination_is_directory = !no_target_directory && kind is Some(Directory)
  if target_directory is Some(_) && !destination_is_directory {
    @stdio.stderr.text.write(
      "ln: target directory is not a directory: '\{destination}'\n",
    )
    @env.exit(1)
    return
  }
  if target_directory is None &&
    targets.length() > 1 &&
    !destination_is_directory {
    @stdio.stderr.text.write(
      "ln: target is not a directory: '\{destination}'\n",
    )
    @env.exit(1)
    return
  }
  let mut failed = false
  for target in targets {
    let link_path = if destination_is_directory {
      @fsops.destination_in(destination, target)
    } else {
      destination
    }
    let created = create_link(target, link_path, options) catch {
      @fsops.FsOpError(message) => {
        @stdio.stderr.text.write(
          "ln: failed to create '\{link_path}': \{message}\n",
        )
        failed = true
        continue
      }
      err => {
        @stdio.stderr.text.write(
          "ln: failed to create '\{link_path}': \{err}\n",
        )
        failed = true
        continue
      }
    }
    if !created {
      failed = true
    }
  }
  if failed {
    @env.exit(1)
  }
}
