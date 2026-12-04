///|
async fn run() -> Unit {
  let (flags, operands) = match
    arguments(
      @env.args()[1:],
      posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    ) {
    Help => {
      @stdio.stdout.text.write(metadata_help())
      return
    }
    Version => {
      @stdio.stdout.text.write("id \{MODULE_VERSION}\n")
      return
    }
    Report(flags, operands) => (flags, operands)
  }
  let modes = ["user", "group", "groups"].filter(mode => flags.contains(mode))
  if modes.length() > 1 {
    raise Failure::Failure("cannot print \"only\" of more than one choice")
  }
  if modes.is_empty() {
    if flags.contains("real") || flags.contains("name") {
      raise Failure::Failure(
        "printing only names or real IDs requires -u, -g, or -G",
      )
    }
    if flags.contains("zero") {
      raise Failure::Failure("option --zero not permitted in default format")
    }
  }
  guard operands.is_empty() else {
    raise Failure::Failure("unexpected operand: " + operands[0])
  }
  guard modes is [mode] else {
    @stdio.stdout.text.write(@report.current(@procfs.credentials()) + "\n")
    return
  }
  let cred = @procfs.credentials()
  let real = flags.contains("real")
  let numeric = match mode {
    "user" => [if real { cred.real_uid } else { cred.effective_uid }]
    "group" => [if real { cred.real_gid } else { cred.effective_gid }]
    _ => cred.groups
  }
  let result = if flags.contains("name") {
    @procfs.local_names(if mode == "user" { Passwd } else { Group }, numeric)
  } else {
    numeric
  }
  @stdio.stdout.text.write(
    if flags.contains("zero") {
      result.join("\u0000") + "\u0000"
    } else {
      result.join(" ") + "\n"
    },
  )
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    Failure::Failure(message) => {
      @stdio.stderr.text.write("id: \{message}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("id: \{err}\n")
      @env.exit(1)
    }
  }
}
