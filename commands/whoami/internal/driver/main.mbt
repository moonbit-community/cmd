///|
async fn run() -> Unit {
  let (flags, operands) = @args.parse_gnu_flags(
    @env.args()[1:],
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    stop=["help", "version"],
  ) catch {
    Failure(message) =>
      raise Failure(message + "\nTry 'whoami --help' for more information.")
  }
  if flags.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if flags.contains("version") {
    @stdio.stdout.text.write("whoami \{MODULE_VERSION}\n")
    return
  }
  if operands is [first, ..] {
    raise Failure(
      "extra operand " +
      @quoting.locale_word(first) +
      "\nTry 'whoami --help' for more information.",
    )
  }
  let cred = @procfs.credentials()
  let names = @procfs.local_names(Passwd, [cred.effective_uid])
  @stdio.stdout.text.write(names[0] + "\n")
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    Failure::Failure(message) => {
      @stdio.stderr.text.write("whoami: \{message}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("whoami: \{err}\n")
      @env.exit(1)
    }
  }
}
