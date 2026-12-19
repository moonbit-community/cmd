///|
async fn run() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("uptime \{MODULE_VERSION}\n")
    return
  }
  guard parsed.operands.is_empty() else {
    raise Failure::Failure("unexpected operand: " + parsed.operands[0])
  }
  guard parsed.contains("pretty") || parsed.contains("since") else {
    raise Failure::Failure("select -p for elapsed system uptime")
  }
  guard @async.platform is Linux else {
    raise Failure::Failure("query requires Linux procfs")
  }
  if parsed.contains("since") {
    let instant = boot_seconds(@fs.read_text("/proc/stat"))
    let zone = @time_zone.load(utc=false)
    @stdio.stdout.text.write(
      @time_zone.format(zone.at_unix(instant), "%F %T") + "\n",
    )
    return
  }
  let data = @fs.read_text("/proc/uptime")
  let seconds = @string.parse_double(data.before(" ").unwrap_or(data[:]))
  @stdio.stdout.text.write(pretty(seconds) + "\n")
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    @args.CliError::CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("uptime: \{message}: '\{option}'\n")
      @env.exit(1)
    }
    Failure::Failure(message) => {
      @stdio.stderr.text.write("uptime: \{message}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("uptime: \{err}\n")
      @env.exit(1)
    }
  }
}
