///|
/// Parse the options shared by cp and mv in command-line order. Updates and
/// repeated target directories are checked as getopt encounters them.
pub fn parse_transfer_options(
  command : String,
  args : ArrayView[String],
  specs : ArrayView[@cli.OptionSpec],
  observe? : (String, String?) -> Unit raise @cli.CliError,
) -> (@cli.ParsedArgs, UpdateMode) raise FsOpError {
  let order = []
  let occurrences : Map[String, Array[String?]] = Map([])
  let mut update = UpdateAll
  let operands = @cli.scan_gnu_options(
    args,
    specs,
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    (name, value) => {
      match name {
        "update" | "update-mode" =>
          update = match value {
            None => UpdateOlder
            Some(text) => gnu_update_mode(text)
          }
        "target-directory" if occurrences.contains(name) =>
          raise @cli.CliError(
            kind=DuplicateOption,
            option=name,
            message="multiple target directories specified",
          )
        _ => ()
      }
      if observe is Some(visit) {
        visit(name, value)
      }
      order.push(name)
      match occurrences.get(name) {
        Some(values) => values.push(value)
        None => occurrences[name] = [value]
      }
      name == "help" || name == "version"
    },
  ) catch {
    @cli.CliError(kind=DuplicateOption, message~, ..) =>
      raise FsOpError(message)
    @cli.CliError(message~, ..) =>
      raise FsOpError(
        message + "\nTry '" + command + " --help' for more information.",
      )
  }
  ({ occurrences, order, operands, }, update)
}

///|
pub fn transfer_backup(
  command : String,
  parsed : @cli.ParsedArgs,
  update : UpdateMode,
  no_clobber~ : Bool,
) -> BackupControl raise FsOpError {
  guard parsed.contains("backup") ||
    parsed.contains("backup-control") ||
    parsed.contains("suffix") else {
    return NoBackup
  }
  let hint = "\nTry '" + command + " --help' for more information."
  if no_clobber ||
    parsed.contains("exchange") ||
    update is (UpdateNone | UpdateNoneFail) {
    let message = if command == "cp" {
      "--backup is mutually exclusive with -n or --update=none-fail"
    } else {
      "cannot combine --backup with --exchange, -n, or --update=none-fail"
    }
    raise FsOpError(message + hint)
  }
  backup_control(parsed.last_value("backup-control")) catch {
    FsOpError(message) => raise FsOpError(message + hint)
  }
}

///|
/// Resolve an explicit GNU backup type or the VERSION_CONTROL default.
pub fn backup_control(explicit : String?) -> BackupControl raise FsOpError {
  let (label, control) = match explicit {
    Some(value) if value != "" => ("backup type", value)
    _ => ("$VERSION_CONTROL", @env.get_env_var("VERSION_CONTROL").unwrap_or(""))
  }
  if control == "" {
    return ExistingBackup
  }
  let canonical = @cli.gnu_choice(label, control, [
    ["none", "off"],
    ["simple", "never"],
    ["existing", "nil"],
    ["numbered", "t"],
  ]) catch {
    @cli.CliError(message~, ..) => raise FsOpError(message)
  }
  parse_backup_control(canonical)
}
