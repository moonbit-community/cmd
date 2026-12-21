///|
const USAGE : String = "Usage: clear [options]\n\nOptions:\n  -T TERM     use this instead of $TERM\n  -V          print curses-version\n  -x          do not try to clear scrollback\n"

///|
async fn run() -> Unit {
  let parsed = @terminal.arguments(@env.args()[1:], option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("clear \{MODULE_VERSION}\n")
    return
  }
  if parsed.contains("curses-version") {
    @stdio.stdout.text.write(@terminal.CURSES_VERSION + "\n")
    return
  }
  guard parsed.operands.is_empty() else {
    @stdio.stderr.text.write(USAGE)
    @env.exit(1)
  }
  let name = parsed
    .last_value("terminal")
    .unwrap_or_else(() => @env.get_env_var("TERM").unwrap_or(""))
  let entry = @terminal.lookup(Some(name)) catch {
    @terminal.TerminalError(code, reason) if code == 2 ||
      reason.has_prefix("unknown terminal '") => {
      @stdio.stderr.text.write("'" + name + "': unknown terminal type.\n")
      @env.exit(1)
    }
    err => raise err
  }
  @stdio.stdout.write(
    @terminal.clear(entry, parsed.contains("keep-scrollback")),
  )
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    @terminal.TerminalError(code, message) => {
      if !message.is_empty() {
        @stdio.stderr.text.write("clear: \{message}\n")
      }
      @env.exit(code)
    }
    @args.CliError::CliError(kind~, option~, ..) => {
      let diagnostic = @terminal.option_diagnostic(kind, option)
      @stdio.stderr.text.write("clear: " + diagnostic + "\n" + USAGE)
      @env.exit(1)
    }
    Failure::Failure(message) => {
      @stdio.stderr.text.write("clear: \{message}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("clear: \{err}\n")
      @env.exit(1)
    }
  }
}
