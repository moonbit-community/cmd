///|
fn parse_duration(value : String) -> Int32 raise {
  let mut multiplier = 1000
  let mut number = value
  if value.has_suffix("ms") {
    multiplier = 1
    number = value[:value.length() - 2].to_owned()
  } else if value.has_suffix("s") {
    number = value[:value.length() - 1].to_owned()
  } else if value.has_suffix("m") {
    multiplier = 60 * 1000
    number = value[:value.length() - 1].to_owned()
  } else if value.has_suffix("h") {
    multiplier = 60 * 60 * 1000
    number = value[:value.length() - 1].to_owned()
  } else if value.has_suffix("d") {
    multiplier = 24 * 60 * 60 * 1000
    number = value[:value.length() - 1].to_owned()
  }
  let parsed = @string.parse_double(number)
  if parsed < 0.0 ||
    parsed != parsed ||
    parsed > 2147483647.0 / multiplier.to_double() {
    fail("duration out of range")
  }
  (parsed * multiplier.to_double()).ceil().to_int()
}

///|
fn duration(value : String) -> Int32 raise Failure {
  parse_duration(value) catch {
    _ => raise Failure("invalid duration: " + value)
  }
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let flags : Set[String] = Set([])
  let mut sig = "TERM"
  let mut grace = 0
  let operands = @args.scan_gnu_options(args, option_specs(), posix=true, (
    name,
    value,
  ) => {
    flags.insert(name)
    match name {
      "kill-after" =>
        grace = duration(value.unwrap()) catch {
          Failure(message) =>
            raise CliError(kind=InvalidValue, option=name, message~)
        }
      "signal" => {
        let upper = value.unwrap().to_upper()
        sig = match upper.strip_prefix("SIG").unwrap_or(upper[:]) {
          "TERM" | "15" => "TERM"
          "HUP" | "1" => "HUP"
          "INT" | "2" => "INT"
          "KILL" | "9" => "KILL"
          _ =>
            raise CliError(
              kind=InvalidValue,
              option=name,
              message="unsupported signal: " + value.unwrap(),
            )
        }
      }
      _ => ()
    }
    name == "help" || name == "version"
  })
  if flags.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return 0
  }
  if flags.contains("version") {
    @stdio.stdout.text.write("timeout \{MODULE_VERSION}\n")
    return 0
  }
  guard operands is [limit, .. command] else {
    raise Failure("missing duration")
  }
  let milliseconds = duration(limit)
  guard command is [program, .. argv] else { raise Failure("missing command") }
  if @async.platform is Windows && sig is ("HUP" | "INT") {
    raise Failure("unsupported signal on Windows: " + sig)
  }
  let handler = if sig == "KILL" {
    @child.hard_cancel()
  } else if @async.platform is Windows {
    // A child without a shared console may never receive CTRL_BREAK_EVENT.
    if grace == 0 {
      @child.hard_cancel()
    } else {
      @child.graceful_cancel(timeout=grace)
    }
  } else {
    // The runtime requires a finite grace interval. Zero disables early escalation.
    @child.graceful_cancel(
      timeout=if grace == 0 { 2147483647 } else { grace },
      signal=match sig {
        "INT" => SIGINT
        "HUP" => SIGHUP
        _ => SIGTERM
      },
    )
  }
  let mut exit_status = 0
  @async.with_task_group(group => {
    let child = @child.spawn(
      group,
      program,
      argv,
      cancel_handler=handler,
      no_console_window=true,
    )
    let status = if milliseconds == 0 {
      Some(child.wait())
    } else {
      @async.with_timeout_opt(milliseconds, () => child.wait())
    }
    let code = match status {
      Some(code) => code
      None => {
        if flags.contains("verbose") {
          @stdio.stderr.text.write(
            "timeout: sending signal \{sig} to command '\{program}'\n",
          )
        }
        child.cancel()
        let result = child.wait()
        if flags.contains("preserve-status") || result == -9 {
          result
        } else {
          124
        }
      }
    }
    exit_status = if code < 0 { 128 - code } else { code }
  }) catch {
    err => {
      @stdio.stderr.text.write("timeout: cannot run '\{program}': \{err}\n")
      return @process.launch_failure_status(
        match err {
          @os_error.OsError(NotFound, ..) => CommandNotFound
          _ => CommandNotInvokable
        },
      )
    }
  }
  exit_status
}

///|
pub async fn run_main() -> Unit {
  let code = run(@env.args()[1:]) catch {
    @args.CliError::CliError(message~, ..) | Failure(message) => {
      @stdio.stderr.text.write("timeout: \{message}\n")
      125
    }
    error => raise error
  }
  if code != 0 {
    @env.exit(code)
  }
}
