///|
async fn run() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write(
      if @env.args()[1:] is ["-V"] {
        "kill from procps-ng 4.0.4\n"
      } else {
        "kill \{MODULE_VERSION}\n"
      },
    )
    return
  }
  guard (parsed.contains("list") || parsed.contains("table")) &&
    !parsed.contains("signal") &&
    !parsed.contains("queue") else {
    raise Failure::Failure("signal delivery is unavailable; use -l SIGNAL")
  }
  guard !(@async.platform is Windows) else {
    raise Failure::Failure("POSIX signal lookup is unavailable on Windows")
  }
  if @async.platform is Linux {
    let names = [
      "HUP", "INT", "QUIT", "ILL", "TRAP", "ABRT", "BUS", "FPE", "KILL", "USR1",
      "SEGV", "USR2", "PIPE", "ALRM", "TERM", "STKFLT", "CHLD", "CONT", "STOP", "TSTP",
      "TTIN", "TTOU", "URG", "XCPU", "XFSZ", "VTALRM", "PROF", "WINCH", "POLL", "PWR",
      "SYS",
    ]
    if parsed.operands.is_empty() {
      let out = StringBuilder()
      for i, name in names {
        if parsed.contains("table") {
          out.write_string((i + 1).to_string().pad_start(2, ' ') + " ")
          if i % 7 == 6 {
            out.write_string(name + "\n")
          } else {
            out.write_string(name.pad_end(8, ' '))
          }
        } else {
          if i > 0 {
            out.write_char(if i == 16 { '\n' } else { ' ' })
          }
          out.write_string(name)
        }
      }
      @stdio.stdout.text.write(out.to_string() + "\n")
      return
    }
    if parsed.operands is [input] {
      let upper = input.to_upper()
      let key = upper.strip_prefix("SIG").unwrap_or(upper[:])
      for i, name in names {
        let number = (i + 1).to_string()
        if key == name[:] || input == number {
          @stdio.stdout.text.write(
            (if input == number { name } else { number }) + "\n",
          )
          return
        }
      }
      raise Failure("unsupported signal: " + input)
    }
  }
  guard parsed.operands is [input] && !parsed.contains("table") else {
    raise Failure("signal tables require Linux")
  }
  let lookup = input
    .to_upper()
    .strip_prefix("SIG")
    .unwrap_or(input.to_upper()[:])
  for
    (name, signal) in [
      ("HUP", @signal.SIGHUP),
      ("INT", SIGINT),
      ("TERM", SIGTERM),
    ] {
    let number = signal.to_int().to_string()
    if lookup == name[:] || input == number {
      @stdio.stdout.text.write(
        (if input == number { name } else { number }) + "\n",
      )
      return
    }
  }
  raise Failure::Failure("unsupported signal: " + input)
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    @args.CliError::CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("kill: \{message}: '\{option}'\n")
      @env.exit(1)
    }
    Failure::Failure(message) => {
      @stdio.stderr.text.write("kill: \{message}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("kill: \{err}\n")
      @env.exit(1)
    }
  }
}
