///|
fn linux_table(names : Array[String], table : Bool) -> String {
  let out = StringBuilder()
  for i, name in names {
    if table {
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
  out.to_string()
}

///|
fn translate(operands : Array[String], table : Bool) -> String raise Failure {
  let names = [
    "HUP", "INT", "QUIT", "ILL", "TRAP", "ABRT", "BUS", "FPE", "KILL", "USR1", "SEGV",
    "USR2", "PIPE", "ALRM", "TERM", "STKFLT", "CHLD", "CONT", "STOP", "TSTP", "TTIN",
    "TTOU", "URG", "XCPU", "XFSZ", "VTALRM", "PROF", "WINCH", "POLL", "PWR", "SYS",
  ]
  if @async.platform is Linux && operands.is_empty() {
    return linux_table(names, table)
  }
  guard operands is [input] && (@async.platform is Linux || !table) else {
    raise Failure("signal tables require Linux")
  }
  let upper = input.to_upper()
  let lookup = upper.strip_prefix("SIG").unwrap_or(upper[:])
  if @async.platform is Linux {
    for i, name in names {
      let number = (i + 1).to_string()
      if lookup == name[:] {
        return number
      }
      if input == number {
        return name
      }
    }
  } else {
    for
      (name, signal) in [
        ("HUP", @signal.SIGHUP),
        ("INT", SIGINT),
        ("TERM", SIGTERM),
      ] {
      let number = signal.to_int().to_string()
      if lookup == name[:] {
        return number
      }
      if input == number {
        return name
      }
    }
  }
  raise Failure("unsupported signal: " + input)
}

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
  let result = translate(parsed.operands, parsed.contains("table"))
  @stdio.stdout.text.write(result + "\n")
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
