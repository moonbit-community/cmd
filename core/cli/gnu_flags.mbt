///|
fn gnu_long_option(
  arg : String,
  prefix : StringView,
  options : Array[(String, OptionSpec)],
  exact_only : ArrayView[String],
) -> (String, OptionSpec) raise CliError {
  if options.iter().find_first(pair => pair.0[:] == prefix) is Some(exact) {
    return exact
  }
  let matches = options.filter(pair => {
    pair.0.has_prefix(prefix) && !exact_only.contains(pair.0)
  })
  guard matches is [first, ..] else {
    raise CliError(
      kind=UnknownOption,
      option=arg,
      message="unrecognized option '" + arg + "'",
    )
  }
  let conflicts = matches.filter(pair => pair.1.name != first.1.name)
  if !conflicts.is_empty() {
    let choices = ["'" + first.0 + "'"]
    for (spelling, _) in conflicts {
      choices.push("'" + spelling + "'")
    }
    raise CliError(
      kind=InvalidValue,
      option=arg,
      message="option '" +
        arg +
        "' is ambiguous; possibilities: " +
        choices.join(" "),
    )
  }
  first
}

///|
/// Visit GNU short clusters and long options in order. A true return stops
/// scanning immediately. A required value can be the next argument even when
/// it starts with '-'. Optional values must be attached. Project aliases in
/// `exact_only` keep their full spellings without changing GNU abbreviations.
/// With `ignore_invalid`, malformed options are skipped and scanning resumes
/// at the next option, including the next letter of a short cluster.
/// `on_operand` observes each operand in its original position among options.
pub fn scan_gnu_options(
  args : ArrayView[String],
  specs : ArrayView[OptionSpec],
  posix~ : Bool,
  exact_only~ : ArrayView[String] = [],
  ignore_invalid~ : Bool = false,
  on_operand? : (String) -> Unit,
  visit : (String, String?) -> Bool raise CliError,
) -> Array[String] raise CliError {
  let longs : Array[(String, OptionSpec)] = []
  for spec in specs {
    match spec.spellings {
      None => longs.push(("--" + spec.name, spec))
      Some(aliases) =>
        for spelling in aliases {
          if spelling.has_prefix("--") {
            longs.push((spelling, spec))
          }
        }
    }
  }
  let operands = []
  let mut options = true
  let mut index = 0
  while index < args.length() {
    let arg = args[index]
    index += 1
    if options && arg == "--" {
      options = false
    } else if !options || arg == "-" || !arg.has_prefix("-") {
      operands.push(arg)
      if on_operand is Some(observe) {
        observe(arg)
      }
      if posix {
        options = false
      }
    } else if arg.has_prefix("--") {
      let equals = arg.find("=")
      let (spelling, spec) = gnu_long_option(
        arg,
        arg[:equals.unwrap_or(arg.length())],
        longs,
        exact_only,
      ) catch {
        _ if ignore_invalid => continue
        error => raise error
      }
      let value = match equals {
        Some(offset) if spec.takes_value => Some(arg[offset + 1:].to_owned())
        Some(_) if ignore_invalid => continue
        Some(_) =>
          raise CliError(
            kind=UnexpectedOptionValue,
            option=spelling,
            message="option '" + spelling + "' doesn't allow an argument",
          )
        None if spec.takes_value && !spec.attached_only => {
          guard index < args.length() else {
            if ignore_invalid {
              continue
            }
            raise CliError(
              kind=MissingOptionValue,
              option=spelling,
              message="option '" + spelling + "' requires an argument",
            )
          }
          index += 1
          Some(args[index - 1])
        }
        None => None
      }
      if visit(spec.name, value) {
        break
      }
    } else {
      for offset, c in arg[1:] {
        guard short_spec(specs, c) is Some(spec) else {
          if ignore_invalid {
            continue
          }
          raise CliError(
            kind=UnknownOption,
            option=c.to_string(),
            message="invalid option -- '" + c.to_string() + "'",
          )
        }
        let value = if !spec.takes_value {
          None
        } else if offset + 2 < arg.length() {
          Some(arg[offset + 2:].to_owned())
        } else if spec.attached_only {
          None
        } else {
          guard index < args.length() else {
            if ignore_invalid {
              break
            }
            raise CliError(
              kind=MissingOptionValue,
              option=c.to_string(),
              message="option requires an argument -- '" + c.to_string() + "'",
            )
          }
          index += 1
          Some(args[index - 1])
        }
        if visit(spec.name, value) {
          return operands
        }
        if spec.takes_value {
          break
        }
      }
    }
  }
  operands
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
  let flags : Set[String] = Set([])
  let operands = scan_gnu_options(args, specs, posix~, (name, _) => {
    flags.insert(name)
    stop.contains(name)
  }) catch {
    CliError(message~, ..) => raise Failure::Failure(message)
  }
  (flags, operands)
}
