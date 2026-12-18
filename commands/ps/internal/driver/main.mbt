///|
async fn run() -> Unit {
  let args = @env.args()[1:]
  let parsed = @args.parse(args, option_specs())
  let mut running = false
  let mut bsd_all = false
  let mut bsd_no_tty = false
  fn add(name : String, value : String?) {
    parsed.order.push(name)
    parsed.occurrences.get_or_init(name, () => []).push(value)
  }
  // Only operands left after consuming Unix option values use BSD syntax.
  let words = parsed.operands.iter()
  while words.next() is Some(arg) {
    if !arg.is_empty() && arg.iter().all(c => c is ('0'..<='9')) {
      add("pid", Some(arg))
    } else if arg is ['p' | 'q' | 'o' | 'O' | 'k' | 'U' | 't', .. rest] &&
      (
        rest.is_empty() ||
        rest[0] is ('0'..<='9') ||
        arg[0] is ('o' | 'O' | 'k' | 'U')
      ) {
      let key = match arg[0] {
        'p' => "pid"
        'q' => "quick-pid"
        'o' => "format"
        'O' => "extra"
        'k' => "sort"
        'U' => "real-user"
        _ => "terminal"
      }
      let value = if rest.is_empty() {
        guard words.next() is Some(next) else {
          raise Failure("missing argument for " + arg)
        }
        next
      } else {
        rest.to_owned()
      }
      add(key, Some(value))
    } else if arg == "L" {
      @stdio.stdout.text.write(@fields.names())
      return
    } else if !arg.is_empty() &&
      arg.iter().all(c => "axrhVwHufnjlmSgTXZcesv".contains(c.to_string())) {
      for ch in arg {
        match ch {
          'a' => bsd_all = true
          'x' => bsd_no_tty = true
          'r' => running = true
          'V' => add("version", None)
          'h' => add("no-headers", None)
          'w' => add("wide", None)
          'H' | 'm' => add("threads", None)
          'u' => add("full", None)
          'n' => add("numeric", None)
          'j' => add("jobs", None)
          'l' => add("long", None)
          'S' => add("cumulative", None)
          'f' => add("forest", None)
          _ =>
            raise Failure("unsupported BSD display option: " + ch.to_string())
        }
      }
    } else {
      raise Failure("unexpected operand: " + arg)
    }
  }
  if parsed.contains("styles") || parsed.contains("date-format") {
    raise Failure("unsupported display style")
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write(
      if !args.contains("--version") {
        "ps from procps-ng 4.0.4\n"
      } else {
        "ps \{MODULE_VERSION}\n"
      },
    )
    return
  }
  guard @async.platform is Linux else {
    raise Failure::Failure("query requires Linux procfs")
  }
  let (output, found) = @fields.rows(parsed, bsd_all~, bsd_no_tty~, running~)
  @stdio.stdout.text.write(output)
  if !found {
    @env.exit(1)
  }
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    @args.CliError::CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("ps: \{message}: '\{option}'\n")
      @env.exit(1)
    }
    Failure::Failure(message) => {
      @stdio.stderr.text.write("ps: \{message}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("ps: \{err}\n")
      @env.exit(1)
    }
  }
}
