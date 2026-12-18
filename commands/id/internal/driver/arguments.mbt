///|
priv enum Request {
  Help
  Version
  Report(Set[String], Array[String])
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
    Help
  } else if flags.contains("version") {
    Version
  } else if flags.contains("context") {
    raise Failure::Failure(
      "--context (-Z) works only on an SELinux-enabled kernel",
    )
  } else {
    Report(flags, operands)
  }
}
