///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  let profile = @textwidth.current()
  let (settings, operands) = match
    parse_request(
      args,
      terminal_dimension("COLUMNS", 80),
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

///|
fn terminal_dimension(name : String, fallback : Int32) -> Int32 {
  guard @env.get_env_var(name) is Some(value) else { return fallback }
  let text = value.trim_start(chars=" \t\r\n\u000b\u000c")
  let digits = if text.has_prefix("+") { text[1:] } else { text }
  guard !digits.is_empty() && digits.iter().all(c => c.is_ascii_digit()) else {
    return fallback
  }
  let size = @string.parse_int(digits, radix=10) catch { _ => return fallback }
  if size > 0 {
    size
  } else {
    fallback
  }
}
