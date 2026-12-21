///|
fn usage_error(message : String) -> @terminal.TerminalError {
  @terminal.TerminalError(
    2,
    message + "\nTry 'tty --help' for more information.",
  )
}

///|
async fn run() -> Unit {
  let (flags, operands) = @args.parse_gnu_flags(
    @env.args()[1:],
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    stop=["help", "version"],
  ) catch {
    Failure(message) => raise usage_error(message)
  }
  if flags.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if flags.contains("version") {
    @stdio.stdout.text.write("tty \{MODULE_VERSION}\n")
    return
  }
  if operands is [operand, ..] {
    raise usage_error("extra operand " + @quoting.locale_word(operand))
  }
  @terminal.require_redirected(0) catch {
    @terminal.TerminalError(_, _) as error => raise error
    error => raise @terminal.TerminalError(2, error.to_string())
  }
  if !flags.contains("silent") {
    @stdio.stdout.text.write("not a tty\n")
  }
  @env.exit(1)
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    @terminal.TerminalError(code, message) => {
      if !message.is_empty() {
        @stdio.stderr.text.write("tty: \{message}\n")
      }
      @env.exit(code)
    }
    error => {
      let message = match @stream.transport_cause(error) {
        @os_error.OsError(_, raw_code=28, ..) if @async.platform
          is (Linux | MacOS) => "No space left on device"
        cause => cause.to_string()
      }
      @stdio.stderr.text.write("tty: write error: \{message}\n")
      @env.exit(3)
    }
  }
}
