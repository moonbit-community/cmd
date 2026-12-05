///|
fn long_spec(specs : ArrayView[OptionSpec], name : String) -> OptionSpec? {
  for spec in specs {
    let matches = match spec.spellings {
      Some(spellings) =>
        spellings.any(s => s.has_prefix("--") && s[2:] == name[:])
      None => spec.name == name
    }
    if matches {
      return Some(spec)
    }
  }
  None
}

///|
fn short_spec(specs : ArrayView[OptionSpec], short : Char) -> OptionSpec? {
  for spec in specs {
    let matches = match spec.spellings {
      Some(spellings) =>
        spellings.any(s => {
          s.length() == 2 && s[0] == '-' && s[1].to_int() == short.to_int()
        })
      None => spec.short == Some(short)
    }
    if matches {
      return Some(spec)
    }
  }
  None
}

///|
fn split_long_option(arg : String) -> (String, String?) {
  for index, char in arg {
    if char == '=' {
      return (arg[2:index].to_owned(), Some(arg[index + 1:].to_owned()))
    }
  }
  (arg[2:].to_owned(), None)
}

///|
fn add_occurrence(
  occurrences : Map[String, Array[String?]],
  order : Array[String],
  spec : OptionSpec,
  value : String?,
) -> Unit raise CliError {
  match occurrences.get(spec.name) {
    Some(_) if !spec.repeatable =>
      raise CliError(
        kind=DuplicateOption,
        option=spec.name,
        message="option may not be repeated",
      )
    Some(values) => values.push(value)
    None => occurrences[spec.name] = [value]
  }
  order.push(spec.name)
}

///|
fn missing_value(spec : OptionSpec) -> CliError {
  CliError(
    kind=MissingOptionValue,
    option=spec.name,
    message="option requires a value",
  )
}

///|
/// For the selected required long options, an empty attached value is a missing
/// argument. The diagnostic preserves the trailing equals sign.
/// For positional options, on_operand reports each operand and the number of
/// preceding entries in the result's option order.
pub fn parse(
  args : ArrayView[String],
  specs : ArrayView[OptionSpec],
  nonempty_attached~ : ArrayView[String] = [],
  on_operand? : (String, Int32) -> Unit,
) -> ParsedArgs raise CliError {
  let occurrences : Map[String, Array[String?]] = Map([])
  let operands : Array[String] = []
  let order : Array[String] = []
  let mut options = true
  let mut index = 0
  while index < args.length() {
    let arg = args[index]
    if options && arg == "--" {
      options = false
      index += 1
      continue
    }
    if !options || arg == "-" || !arg.has_prefix("-") {
      operands.push(arg)
      if on_operand is Some(observe) {
        observe(arg, order.length())
      }
      index += 1
      continue
    }
    if arg.has_prefix("--") {
      let (name, attached) = split_long_option(arg)
      guard long_spec(specs, name) is Some(spec) else {
        raise CliError(
          kind=UnknownOption,
          option=name,
          message="unknown option",
        )
      }
      if spec.attached_only {
        add_occurrence(occurrences, order, spec, attached)
      } else if spec.takes_value {
        let value = match attached {
          Some("") if nonempty_attached.contains(spec.name) =>
            raise CliError(
              kind=MissingOptionValue,
              option=name + "=",
              message="option requires a value",
            )
          Some(value) => value
          None => {
            index += 1
            if index >= args.length() {
              raise missing_value(spec)
            }
            args[index]
          }
        }
        add_occurrence(occurrences, order, spec, Some(value))
      } else {
        if attached is Some(_) {
          raise CliError(
            kind=UnexpectedOptionValue,
            option=name,
            message="flag does not accept a value",
          )
        }
        add_occurrence(occurrences, order, spec, None)
      }
      index += 1
      continue
    }
    let cluster = arg[1:]
    let mut offset = 0
    while offset < cluster.length() {
      guard cluster[offset].to_char() is Some(short) else {
        raise CliError(
          kind=UnknownOption,
          option=cluster[offset:offset + 1].to_owned(),
          message="short option is not an ASCII character",
        )
      }
      guard short_spec(specs, short) is Some(spec) else {
        raise CliError(
          kind=UnknownOption,
          option=short.to_string(),
          message="unknown short option",
        )
      }
      if spec.attached_only && offset + 1 == cluster.length() {
        add_occurrence(occurrences, order, spec, None)
        break
      } else if spec.takes_value {
        let remaining = cluster[offset + 1:].to_owned()
        let value = if remaining != "" && spec.allow_attached {
          remaining
        } else {
          index += 1
          if index >= args.length() {
            raise missing_value(spec)
          }
          args[index]
        }
        add_occurrence(occurrences, order, spec, Some(value))
        offset = cluster.length()
      } else {
        add_occurrence(occurrences, order, spec, None)
        offset += 1
      }
    }
    index += 1
  }
  { occurrences, operands, order, }
}

///|
/// Parse a positive timeout expressed in seconds and return milliseconds.
/// The result is bounded by the integer range accepted by async timers.
pub fn parse_idle_timeout(value : String) -> Int32 raise CliError {
  let seconds = @string.parse_double(value) catch {
    _ =>
      raise CliError(
        kind=InvalidValue,
        option="idle-timeout",
        message="timeout must be a positive number of seconds",
      )
  }
  if seconds.is_nan() ||
    seconds.is_inf() ||
    seconds <= 0.0 ||
    seconds > 2147483.647 {
    raise CliError(
      kind=InvalidValue,
      option="idle-timeout",
      message="timeout must be between 0 and 2147483.647 seconds",
    )
  }
  (seconds * 1000.0).ceil().to_int()
}
