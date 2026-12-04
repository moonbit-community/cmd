///|
fn long_flag(
  arg : String,
  options : Array[(String, String)],
) -> String raise Failure {
  let equals = arg.find("=")
  let prefix = arg[:equals.unwrap_or(arg.length())]
  let matches = options.filter(pair => pair.0.has_prefix(prefix))
  let (spelling, name) = if matches
    .iter()
    .find_first(pair => pair.0[:] == prefix)
    is Some(exact) {
    exact
  } else {
    guard matches is [first, ..] else {
      raise Failure::Failure("unrecognized option '" + arg + "'")
    }
    let conflicts = matches.filter(pair => pair.1 != first.1)
    if !conflicts.is_empty() {
      let choices = ["'" + first.0 + "'"]
      for (spelling, _) in conflicts {
        choices.push("'" + spelling + "'")
      }
      raise Failure::Failure(
        "option '" + arg + "' is ambiguous; possibilities: " + choices.join(" "),
      )
    }
    first
  }
  if equals is Some(_) {
    raise Failure::Failure(
      "option '" + spelling + "' doesn't allow an argument",
    )
  }
  name
}

///|
/// Read GNU options that take no values. Stop as soon as a flag in `stop`
/// is seen so commands can act on help, version and other immediate requests.
pub fn parse_gnu_flags(
  args : ArrayView[String],
  specs : ArrayView[OptionSpec],
  posix~ : Bool,
  stop~ : ArrayView[String],
) -> (Set[String], Array[String]) raise Failure {
  let longs : Array[(String, String)] = []
  for spec in specs {
    match spec.spellings {
      None => longs.push(("--" + spec.name, spec.name))
      Some(aliases) =>
        for spelling in aliases {
          if spelling.has_prefix("--") {
            longs.push((spelling, spec.name))
          }
        }
    }
  }
  let flags : Set[String] = Set([])
  let operands = []
  let mut options = true
  for arg in args {
    if options && arg == "--" {
      options = false
    } else if !options || arg == "-" || !arg.has_prefix("-") {
      operands.push(arg)
      if posix {
        options = false
      }
    } else if arg.has_prefix("--") {
      let name = long_flag(arg, longs)
      flags.insert(name)
      if stop.contains(name) {
        break
      }
    } else {
      for c in arg[1:] {
        guard short_spec(specs, c) is Some(spec) else {
          raise Failure::Failure("invalid option -- '" + c.to_string() + "'")
        }
        flags.insert(spec.name)
        if stop.contains(spec.name) {
          return (flags, operands)
        }
      }
    }
  }
  (flags, operands)
}
