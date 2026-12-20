///|
priv enum Interaction {
  Default
  Force
  Once
  Always
}

///|
fn interaction(parsed : @args.ParsedArgs) -> Interaction raise @args.CliError {
  let mut mode = Default
  for (option, value) in parsed.ordered_options() {
    match option {
      "force" => mode = Force
      "prompt-each" => mode = Always
      "prompt-once" => mode = Once
      "interactive" =>
        match
          @args.gnu_choice("--interactive", value.unwrap_or("always"), [
            ["never", "no", "none"],
            ["once"],
            ["always", "yes"],
          ]) {
          "once" => mode = Once
          "always" => mode = Always
          _ => if !(mode is Force) { mode = Default }
        }
      _ => ()
    }
  }
  mode
}

///|
priv struct RmOptions {
  recursive : Bool
  interaction : Interaction
  empty_directories : Bool
  one_file_system : Bool
  verbose : Bool
}

///|
priv enum Removal {
  Visit(String, String)
  FinishDirectory(String, String)
}

///|
fn child_label(parent : String, name : String) -> String {
  parent +
  (if parent.has_suffix("/") ||
    (@async.platform is Windows && parent.has_suffix("\\")) {
    ""
  } else {
    "/"
  }) +
  name
}

///|
async fn confirm(message : String) -> Bool {
  @stdio.stderr.text.write("rm: \{message}? ")
  match @stdio.stdin.text.read_until("\n") {
    Some(answer) => answer.has_prefix("y") || answer.has_prefix("Y")
    None => false
  }
}

///|
fn remove_error(path : String, error : Error) -> String {
  match error {
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    @xfs.IOError(message) => {
      guard message.strip_prefix("Failed to remove file \{path}: ")
        is Some(reason) else {
        return message
      }
      reason.before(" (os error ").unwrap_or(reason).to_owned()
    }
    _ => error.to_string()
  }
}

///|
async fn report_error(
  path : String,
  label : String,
  error : Error,
  directory : Bool,
) -> Unit {
  let denied = match error {
    @os_error.OsError(AccessDenied, ..) => true
    _ => false
  }
  let message = if directory && !denied {
    let nonempty = try
      !@fs.readdir(path, include_hidden=true, sort=false).is_empty()
    catch {
      _ => false
    }
    if nonempty {
      "Directory not empty"
    } else {
      remove_error(path, error)
    }
  } else {
    remove_error(path, error)
  }
  @stdio.stderr.text.write(
    "rm: cannot remove \{@quoting.shell_name(label, force=true)}: \{message}\n",
  )
}

///|
async fn file_type(path : String, kind : @fs.FileKind) -> String {
  match kind {
    Regular =>
      if @fs.file_size(path) == 0L {
        "regular empty file"
      } else {
        "regular file"
      }
    Directory => "directory"
    SymLink => "symbolic link"
    Socket => "socket"
    Pipe => "fifo"
    BlockDevice => "block special file"
    CharDevice => "character special file"
    _ => "weird file"
  }
}

///|
async fn item_prompt(
  path : String,
  label : String,
  kind : @fs.FileKind,
  descend : Bool,
) -> Bool {
  let write_protected = !(kind is SymLink) && !@fs.can_write(path)
  if descend {
    confirm(
      "descend into " +
      (if write_protected { "write-protected " } else { "" }) +
      "directory " +
      @quoting.shell_name(label, force=true),
    )
  } else {
    confirm(
      "remove " +
      (if write_protected { "write-protected " } else { "" }) +
      file_type(path, kind) +
      " " +
      @quoting.shell_name(label, force=true),
    )
  }
}

///|
async fn remove_operand(operand : String, options : RmOptions) -> Bool {
  // A trailing separator makes the host resolve a directory link even for a
  // no-follow kind query. Inspect the final entry before traversal or prompts.
  let entry = @fsops.strip_source_slashes(operand)
  if entry != operand {
    let kind = @fsops.kind_if_exists(entry) catch {
      error => {
        report_error(entry, operand, error, false)
        return false
      }
    }
    if kind is Some(SymLink) {
      @stdio.stderr.text.write(
        "rm: refusing to traverse symbolic link with trailing separator '\{operand}'\n",
      )
      return false
    }
  }
  let pending : Array[Removal] = [Visit(operand, operand)]
  let mut failed = false
  while pending.pop() is Some(work) {
    let (path, label, kind) = match work {
      FinishDirectory(path, label) => {
        if options.one_file_system && failed {
          continue
        }
        (path, label, @fs.Directory)
      }
      Visit(path, label) => {
        let kind = @fsops.kind_if_exists(path) catch {
          error => {
            report_error(path, label, error, false)
            failed = true
            continue
          }
        }
        guard kind is Some(kind) else {
          if !(options.interaction is Force) {
            @stdio.stderr.text.write(
              "rm: cannot remove \{@quoting.shell_name(label, force=true)}: No such file or directory\n",
            )
            failed = true
          }
          continue
        }
        (path, label, kind)
      }
    }
    if work is Visit(_, _) && kind is Directory {
      if options.recursive && options.one_file_system && path != operand {
        @stdio.stderr.text.write(
          "rm: --one-file-system requires filesystem device IDs for nested directory " +
          @quoting.shell_name(label, force=true) +
          "\n",
        )
        failed = true
        continue
      }
      if !options.recursive && !options.empty_directories {
        @stdio.stderr.text.write(
          "rm: cannot remove \{@quoting.shell_name(label, force=true)}: Is a directory\n",
        )
        failed = true
        continue
      }
      if options.recursive || options.interaction is Always {
        let entries = @fs.readdir(
          path,
          include_hidden=true,
          include_special=false,
          sort=false,
        ) catch {
          error => {
            report_error(path, label, error, true)
            failed = true
            continue
          }
        }
        if !entries.is_empty() {
          guard options.recursive else {
            @stdio.stderr.text.write(
              "rm: cannot remove \{@quoting.shell_name(label, force=true)}: Is a directory\n",
            )
            failed = true
            continue
          }
          if options.interaction is Always &&
            !item_prompt(path, label, Directory, true) {
            continue
          }
          pending.push(FinishDirectory(path, label))
          for index = entries.length() - 1; index >= 0; index = index - 1 {
            pending.push(
              Visit(
                @fsops.path_in(path, entries[index]),
                child_label(label, entries[index]),
              ),
            )
          }
          continue
        }
      }
    }
    if options.interaction is Always && !item_prompt(path, label, kind, false) {
      continue
    }
    try {
      if kind is Directory {
        @dir.remove(path)
      } else {
        // A file can become a directory while rm waits for confirmation.
        @xfs.remove_file(path) catch {
          @xfs.IOError(_) as error => {
            // Recheck only after failure to recover typed path errors for -f.
            ignore(@fs.kind(path, follow_symlink=false))
            raise error
          }
        }
      }
    } catch {
      @os_error.OsError(NotFound, ..) if options.interaction is Force =>
        continue
      error => {
        report_error(path, label, error, kind is Directory)
        failed = true
        continue
      }
    }
    if options.verbose {
      let prefix = if kind is Directory {
        "removed directory "
      } else {
        "removed "
      }
      @stdio.stdout.text.write(
        prefix + @quoting.shell_name(label, force=true) + "\n",
      )
    }
  }
  !failed
}

///|
pub async fn run_main() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("rm: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("rm \{MODULE_VERSION}\n")
    return
  }
  let preserve_root = parsed.last_occurrence([
      "preserve-root", "no-preserve-root",
    ]) !=
    Some("no-preserve-root")
  let mode = interaction(parsed) catch {
    CliError(message~, ..) => {
      @stdio.stderr.text.write(
        "rm: \{message}\nTry 'rm --help' for more information.\n",
      )
      @env.exit(1)
      return
    }
  }
  let options : RmOptions = {
    recursive: parsed.contains("recursive"),
    interaction: mode,
    empty_directories: parsed.contains("dir"),
    one_file_system: parsed.contains("one-file-system"),
    verbose: parsed.contains("verbose"),
  }
  let paths = parsed.operands
  if paths.is_empty() {
    if mode is Force {
      return
    }
    @stdio.stderr.text.write(
      "rm: missing operand\nTry 'rm --help' for more information.\n",
    )
    @env.exit(1)
    return
  }
  if mode is Once && (options.recursive || paths.length() > 3) {
    let noun = if paths.length() == 1 { "argument" } else { "arguments" }
    let recursive = if options.recursive { " recursively" } else { "" }
    if !confirm("remove \{paths.length()} \{noun}\{recursive}") {
      return
    }
  }
  let mut failed = false
  for path in paths {
    if protects_removal_operand(path, preserve_root~) {
      @stdio.stderr.text.write(
        "rm: refusing to remove protected path '\{path}'\n",
      )
      failed = true
      continue
    }
    if !remove_operand(path, options) {
      failed = true
    }
  }
  if failed {
    @env.exit(1)
  }
}
