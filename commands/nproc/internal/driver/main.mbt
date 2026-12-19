///|
async fn run() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("nproc \{MODULE_VERSION}\n")
    return
  }
  guard parsed.operands.is_empty() else {
    raise Failure::Failure("unexpected operand: " + parsed.operands[0])
  }
  let mut ignore = 0UL
  for raw in parsed.values("ignore") {
    let text = raw.trim_start(chars=" \t\r\n\u000b\u000c")
    guard decimal(text.strip_prefix("+").unwrap_or(text)) is Some(n) else {
      raise Failure("invalid number: " + @quoting.locale_word(raw))
    }
    ignore = n
  }
  let count = if parsed.contains("all") {
    guard @async.platform is Linux else {
      raise Failure::Failure("configured CPU count requires Linux sysfs")
    }
    let entries = @fs.readdir("/sys/devices/system/cpu")
    let cpus = entries
      .iter()
      .filter(name => {
        name.strip_prefix("cpu") is Some(number) &&
        !number.is_empty() &&
        number.iter().all(ch => ch.is_ascii_digit())
      })
      .count()
    guard cpus > 0 else { raise Failure::Failure("no configured CPU entries") }
    cpus.to_uint64()
  } else {
    let limit = omp("OMP_THREAD_LIMIT").unwrap_or(0xffffffffffffffffUL)
    match omp("OMP_NUM_THREADS") {
      Some(threads) => threads.min(limit)
      None => {
        guard @async.platform is Linux else {
          raise Failure::Failure("CPU affinity requires Linux procfs")
        }
        current().min(limit)
      }
    }
  }
  @stdio.stdout.text.write(
    (if count > ignore { count - ignore } else { 1UL }).to_string() + "\n",
  )
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    @args.CliError::CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("nproc: \{message}: '\{option}'\n")
      @env.exit(1)
    }
    Failure::Failure(message) => {
      @stdio.stderr.text.write("nproc: \{message}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("nproc: \{err}\n")
      @env.exit(1)
    }
  }
}
