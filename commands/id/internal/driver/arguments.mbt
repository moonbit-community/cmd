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
  let specs = option_specs()
  let longs = specs.filter(spec => spec.name != "compatibility")
  let flags : Set[String] = Set([])
  let operands = []
  let mut options = true
  fn accept(name : String) -> Request? raise Failure {
    match name {
      "help" => Some(Help)
      "version" => Some(Version)
      "context" =>
        raise Failure::Failure(
          "--context (-Z) works only on an SELinux-enabled kernel",
        )
      _ => {
        flags.insert(name)
        None
      }
    }
  }
  for arg in args {
    if options && arg == "--" {
      options = false
    } else if !options || arg == "-" || !arg.has_prefix("-") {
      operands.push(arg)
      if posix {
        options = false
      }
    } else if arg.has_prefix("--") {
      let equals = arg.find("=")
      let name = arg[2:equals.unwrap_or(arg.length())]
      let matches = longs.filter(spec => spec.name.has_prefix(name))
      let spec = if matches.iter().find_first(spec => spec.name[:] == name)
        is Some(exact) {
        exact
      } else {
        match matches {
          [] => raise usage_error("unrecognized option '" + arg + "'")
          [spec] => spec
          _ => {
            let choices = matches.map(spec => "'--" + spec.name + "'")
            raise usage_error(
              "option '" +
              arg +
              "' is ambiguous; possibilities: " +
              choices.join(" "),
            )
          }
        }
      }
      if equals is Some(_) {
        raise usage_error(
          "option '--" + spec.name + "' doesn't allow an argument",
        )
      }
      if accept(spec.name) is Some(request) {
        return request
      }
    } else {
      for c in arg[1:] {
        guard specs.iter().find_first(spec => spec.short == Some(c))
          is Some(spec) else {
          raise usage_error("invalid option -- '" + c.to_string() + "'")
        }
        if accept(spec.name) is Some(request) {
          return request
        }
      }
    }
  }
  Report(flags, operands)
}
