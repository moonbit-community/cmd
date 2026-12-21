///|
async fn run() -> Unit {
  let (flags, operands) = @args.parse_gnu_flags(
    @env.args()[1:],
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    stop=["help", "version"],
  ) catch {
    Failure(message) =>
      raise Failure(message + "\nTry 'groups --help' for more information.")
  }
  if flags.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if flags.contains("version") {
    @stdio.stdout.text.write("groups \{MODULE_VERSION}\n")
    return
  }
  if operands.is_empty() {
    let cred = @procfs.credentials()
    let names = @procfs.local_names(Group, cred.groups)
    @stdio.stdout.text.write(names.join(" ") + "\n")
    return
  }
  let accounts = @procfs.LocalAccounts::open()
  let mut failed = false
  for operand in operands {
    try {
      guard accounts.user(operand) is Some(user) else {
        @stdio.stderr.text.write(
          "groups: " + @quoting.locale_word(operand) + ": no such user\n",
        )
        failed = true
        continue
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
