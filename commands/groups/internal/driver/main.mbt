///|
async fn run() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("groups \{MODULE_VERSION}\n")
    return
  }
  if parsed.operands.is_empty() {
    let cred = @procfs.credentials()
    let names = @procfs.local_names(Group, cred.groups)
    @stdio.stdout.text.write(names.join(" ") + "\n")
    return
  }
  let accounts = @procfs.LocalAccounts::open()
  let mut failed = false
  for operand in parsed.operands {
    try {
      guard accounts.user(operand) is Some(user) else {
        raise Failure::Failure(@quoting.locale_word(operand) + ": no such user")
      }
      let fields = accounts.group_ids(user)
      for i, gid in fields {
        match accounts.group_name(gid) {
          Some(name) => fields[i] = name
          None => {
            @stdio.stderr.text.write(
              "groups: cannot find name for group ID \{gid}\n",
            )
            failed = true
          }
        }
      }
      @stdio.stdout.text.write(operand + " : " + fields.join(" ") + "\n")
    } catch {
      Failure::Failure(message) => {
        @stdio.stderr.text.write("groups: \{message}\n")
        failed = true
      }
      err => raise err
    }
  }
  if failed {
    @env.exit(1)
  }
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    @args.CliError::CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("groups: \{message}: '\{option}'\n")
      @env.exit(1)
    }
    Failure::Failure(message) => {
      @stdio.stderr.text.write("groups: \{message}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("groups: \{err}\n")
      @env.exit(1)
    }
  }
}
