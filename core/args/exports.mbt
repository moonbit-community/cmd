///|
/// The original package owns the public constructors so qualified error
/// patterns and callbacks keep the same type across both import paths.
pub using @cli {
  type CliError,
  type ErrorKind,
  type OptionSpec,
  type ParsedArgs,
  flag,
  option,
  optional,
  parse,
  gnu_choice,
  parse_gnu_flags,
  scan_gnu_options,
  parse_idle_timeout,
}
