///|
/// The compatibility target for the ncurses clear and tput commands.
pub const CURSES_VERSION : String = "ncurses 6.4.20240113"

///|
/// ncurses exits as soon as getopt reaches -V. An attached -T value may
/// contain V, and an invalid option ahead of -V still takes precedence.
pub fn arguments(
  args : ArrayView[String],
  specs : ArrayView[@args.OptionSpec],
) -> @args.ParsedArgs raise {
  let mut i = 0
  while i < args.length() {
    let arg = args[i]
    if arg == "--" {
      break
    }
    if arg == "--terminal" {
      i += 2
      continue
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
            return @args.parse(prefix, specs)
          }
          _ => ()
        }
      }
    }
    i += 1
  }
  @args.parse(args, specs)
}

///|
pub fn option_diagnostic(kind : @args.ErrorKind, option : String) -> String {
  match kind {
    MissingOptionValue => "option requires an argument -- 'T'"
    _ =>
      "invalid option -- '" +
      (if option.length() == 1 { option } else { "-" }) +
      "'"
  }
}
