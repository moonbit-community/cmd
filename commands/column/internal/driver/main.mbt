///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  let width = @string.parse_int(@env.get_env_var("COLUMNS").unwrap_or("80")) catch {
    _ => 80
  }
  let profile = @textwidth.current()
  let (settings, operands) = match
    parse_request(
      args,
      if width > 0 {
        width
      } else {
        80
      },
      posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
      profile~,
    ) {
    Help => {
      @stdio.stdout.text.write(metadata_help())
      return
    }
    Version => {
      @stdio.stdout.text.write("column \{MODULE_VERSION}\n")
      return
    }
    UpstreamVersion => {
      @stdio.stdout.text.write("column from util-linux 2.40\n")
      return
    }
    Invalid(message) => {
      @stdio.stderr.text.write("column: \{message}\n")
      @env.exit(1)
      return
    }
    Render(settings, operands) => (settings, operands)
  }
  let failed = run_layout(operands, settings, profile~) catch {
    InputError(message) => {
      @stdio.stderr.text.write("column: read failed: \{message}\n")
      true
    }
    Failure::Failure(message) => {
      @stdio.stderr.text.write("column: \{message}\n")
      true
    }
    err => {
      @stdio.stderr.text.write("column: \{@stream.transport_cause(err)}\n")
      true
    }
  }
  if failed {
    @env.exit(1)
  }
}
