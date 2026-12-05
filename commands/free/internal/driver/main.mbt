///|
async fn show(settings : Settings) -> Unit {
  guard @async.platform is Linux else {
    raise Failure::Failure("query requires Linux procfs")
  }
  let mut remaining = settings.count
  let mut second = None
  let mut sample = ""
  while true {
    let now = @env.now() / 1000UL
    if second != Some(now) {
      let data = @fs.read_text("/proc/meminfo") catch {
        @os_error.OsError(NotFound, ..) =>
          raise Failure::Failure(
            "Memory information file /proc/meminfo does not exist",
          )
        _ => raise Failure::Failure("Unable to create meminfo structure")
      }
      sample = @memory.report(data, settings.scale, settings.layout)
      second = Some(now)
    }
    if remaining == Some(1) {
      @stdio.stdout.text.write(sample)
      break
    }
    if settings.layout is Line {
      @stdio.stdout.text.write(sample[:sample.length() - 1].to_owned())
    } else {
      @stdio.stdout.text.write(sample)
    }
    remaining = remaining.map(n => n - 1)
    @async.sleep(settings.interval_ms)
    @stdio.stdout.text.write("\n")
  }
}

///|
pub async fn run_main() -> Unit {
  match
    arguments(
      @env.args()[1:],
      posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    ) {
    Help => @stdio.stdout.text.write(metadata_help())
    PackageVersion => @stdio.stdout.text.write("free \{MODULE_VERSION}\n")
    ProcpsVersion => @stdio.stdout.text.write("free from procps-ng 4.0.4\n")
    Invalid(message) => {
      @stdio.stderr.text.write("free: " + message + "\n")
      @env.exit(1)
    }
    Usage(message) => {
      if message is Some(text) {
        @stdio.stderr.text.write("free: " + text + "\n")
      }
      @stdio.stderr.text.write(
        "\nUsage:\n " + metadata_help()["Usage: ".length():].to_owned(),
      )
      @env.exit(1)
    }
    Report(settings) =>
      show(settings) catch {
        Failure::Failure(message) => {
          @stdio.stderr.text.write("free: " + message + "\n")
          @env.exit(1)
        }
        err => {
          @stdio.stderr.text.write("free: \{err}\n")
          @env.exit(1)
        }
      }
  }
}
