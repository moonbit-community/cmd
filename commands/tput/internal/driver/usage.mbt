///|
/// ncurses exits as soon as getopt reaches -V. An attached -T value may
/// contain V, and an invalid option ahead of -V still takes precedence.
fn arguments(args : ArrayView[String]) -> @cli.ParsedArgs raise {
  let mut i = 0
  while i < args.length() {
    let arg = args[i]
    if arg == "--" {
      break
    }
    if arg.has_prefix("-") && !arg.has_prefix("--") {
      for j = 1; j < arg.length(); j = j + 1 {
        match arg[j] {
          'T' => {
            if j + 1 == arg.length() {
              i += 1
            }
            break
          }
          'V' => {
            let prefix = args[:i].to_owned()
            prefix.push(arg[:j + 1].to_owned())
            return @cli.parse(prefix, option_specs())
          }
          _ => ()
        }
      }
    }
    i += 1
  }
  @cli.parse(args, option_specs())
}

///|
fn usage_error() -> String {
  "Usage: tput [options] [command]\n\nOptions:\n  -S <<       read commands from standard input\n  -T TERM     use this instead of $TERM\n  -V          print curses-version\n  -v          verbose, show warnings\n  -x          do not try to clear scrollback\n\nCommands:\n  clear       clear the screen\n  init        initialize the terminal\n  reset       reinitialize the terminal\n  capname     unlike clear/init/reset, print value for capability \"capname\"\n"
}
