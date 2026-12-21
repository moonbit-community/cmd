///|
priv enum Request {
  Help
  Version
  Report(
    @report.OutputMode,
    names~ : Bool,
    real~ : Bool,
    zero~ : Bool,
    Array[String],
  )
}

///|
fn usage_error(message : String) -> Failure {
  Failure::Failure(message + "\nTry 'id --help' for more information.")
}

///|
fn arguments(args : ArrayView[String], posix~ : Bool) -> Request raise Failure {
  let (flags, operands) = @args.parse_gnu_flags(args, option_specs(), posix~, stop=[
    "help", "version", "context",
  ]) catch {
    Failure::Failure(message) => raise usage_error(message)
  }
  if flags.contains("help") {
    return Help
  }
  if flags.contains("version") {
    return Version
  }
  if flags.contains("context") {
    raise Failure("--context (-Z) works only on an SELinux-enabled kernel")
  }
  let names = flags.contains("name")
  let real = flags.contains("real")
  let zero = flags.contains("zero")
  let mode : @report.OutputMode = match
    (flags.contains("user"), flags.contains("group"), flags.contains("groups")) {
    (true, false, false) => User
    (false, true, false) => Group
    (false, false, true) => Groups
    (false, false, false) => {
      if real || names {
        raise Failure("printing only names or real IDs requires -u, -g, or -G")
      }
      if zero {
        raise Failure("option --zero not permitted in default format")
      }
      Full
    }
    _ => raise Failure("cannot print \"only\" of more than one choice")
  }
  Report(mode, names~, real~, zero~, operands)
}
