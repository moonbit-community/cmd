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
  let mode : @report.OutputMode = match modes {
    ["user"] => User
    ["group"] => Group
    ["groups"] => Groups
    _ => Full
  }
  let zero = flags.contains("zero")
  let names = flags.contains("name")
  let separator = if zero { "\u0000" } else { " " }
  if !operands.is_empty() {
    let end = if zero {
      if mode is Groups && operands.length() > 1 {
        "\u0000\u0000"
      } else {
        "\u0000"
      }
    } else {
      "\n"
    }
    let accounts = @procfs.LocalAccounts::open()
    let mut failed = false
    for operand in operands {
      let (fields, errors) = try {
        guard accounts.user(operand, numeric=true) is Some(user) else {
          raise Failure::Failure(
            @quoting.locale_word(operand) + ": no such user",
          )
        }
        @report.named(accounts, user, mode, names~)
      } catch {
        Failure::Failure(message) => {
          @stdio.stderr.text.write("id: \{message}\n")
          failed = true
          continue
        }
        err => raise err
      }
      for error in errors {
        @stdio.stderr.text.write("id: \{error}\n")
        failed = true
      }
      @stdio.stdout.text.write(fields.join(separator) + end)
    }
    if failed {
      @env.exit(1)
    }
    return
  }
  let cred = @procfs.credentials()
  let real = flags.contains("real")
  let numeric = match mode {
    Full => {
      @stdio.stdout.text.write(@report.current(cred) + "\n")
      return
    }
    User => [if real { cred.real_uid } else { cred.effective_uid }]
    Group => [if real { cred.real_gid } else { cred.effective_gid }]
    Groups => cred.groups
  }
  let result = if names {
    @procfs.local_names(if mode is User { Passwd } else { Group }, numeric)
  } else {
    numeric
  }
  @stdio.stdout.text.write(
    result.join(separator) + (if zero { "\u0000" } else { "\n" }),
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
