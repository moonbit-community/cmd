///|
fn long_spec(specs : ArrayView[OptionSpec], name : StringView) -> OptionSpec? {
  for spec in specs {
    match spec.spellings {
      None => if spec.name[:] == name { return Some(spec) }
      Some(spellings) =>
        for spelling in spellings {
          if spelling.has_prefix("--") && spelling[2:] == name {
            return Some(spec)
          }
        }
    }
  }
  None
}

///|
fn short_spec(specs : ArrayView[OptionSpec], short : Char) -> OptionSpec? {
  let length = 1 + short.utf16_len()
  for spec in specs {
    match spec.spellings {
      None => if spec.short is Some(c) && c == short { return Some(spec) }
      Some(spellings) =>
        for spelling in spellings {
          if spelling.length() != length || spelling[0] != '-' {
            continue
          }
          let matches = if length == 2 {
            spelling[1].to_int() == short.to_int()
          } else {
            spelling.get_char(1) == Some(short)
          }
          if matches {
            return Some(spec)
          }
        }
    }
  }
  None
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
  let order = []
  let operands = scan(
    args,
    specs,
    Exact(nonempty_attached),
    on_operand=arg => {
      if on_operand is Some(observe) {
        observe(arg, order.length())
      }
    },
    (spec, value) => {
      add_occurrence(occurrences, order, spec, value)
      false
    },
  )
  { occurrences, operands, order, }
}

///|
priv enum Syntax {
  Exact(ArrayView[String])
  Gnu(posix~ : Bool, exact_only~ : ArrayView[String], ignore_invalid~ : Bool)
}

///|
/// The caller has already advanced past the option. Only a separate
/// required value consumes an additional word.
fn read_long(
  arg : String,
  specs : ArrayView[OptionSpec],
  syntax : Syntax,
  next : String?,
) -> (OptionSpec, String?, Int32) raise CliError {
  let equals = arg.find("=")
  let name = arg[2:equals.unwrap_or(arg.length())]
  let (spec, spelling) = match long_spec(specs, name) {
    Some(spec) => (spec, name)
    None =>
      match syntax {
        Exact(_) =>
          raise CliError(
            kind=UnknownOption,
            option=name.to_owned(),
            message="unknown option",
          )
        Gnu(exact_only~, ..) => gnu_prefix(arg, name, specs, exact_only)
      }
  }
  if equals is Some(offset) {
    if !spec.takes_value {
      let (option, message) = match syntax {
        Exact(_) => (name.to_owned(), "flag does not accept a value")
        Gnu(..) =>
          ("--\{spelling}", "option '--\{spelling}' doesn't allow an argument")
      }
      raise CliError(kind=UnexpectedOptionValue, option~, message~)
    }
    let attached = arg[offset + 1:]
    if attached.is_empty() &&
      !spec.attached_only &&
      syntax is Exact(nonempty) &&
      nonempty.contains(spec.name) {
      raise CliError(
        kind=MissingOptionValue,
        option=name.to_owned() + "=",
        message="option requires a value",
      )
    }
    return (spec, Some(attached.to_owned()), 0)
  }
  if !spec.takes_value || spec.attached_only {
    return (spec, None, 0)
  }
  guard next is Some(value) else {
    if syntax is Exact(_) {
      raise missing_value(spec)
    }
    let option = "--\{spelling}"
    raise CliError(
      kind=MissingOptionValue,
      option~,
      message="option '" + option + "' requires an argument",
    )
  }
  (spec, Some(value), 1)
}

///|
fn scan(
  args : ArrayView[String],
  specs : ArrayView[OptionSpec],
  syntax : Syntax,
  on_operand? : (String) -> Unit,
  visit : (OptionSpec, String?) -> Bool raise CliError,
) -> Array[String] raise CliError {
  let operands = []
  let permissive = syntax is Gnu(ignore_invalid=true, ..)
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
      if syntax is Gnu(posix=true, ..) {
        options = false
      }
    } else if arg.has_prefix("--") {
      let (spec, value, consumed) = read_long(
        arg,
        specs,
        syntax,
        args.get(index),
      ) catch {
        _ if permissive => continue
        error => raise error
      }
      index += consumed
      if visit(spec, value) {
        break
      }
    } else {
      for offset, short in arg[1:] {
        guard short_spec(specs, short) is Some(spec) else {
          if permissive {
            continue
          }
          // Preserve the exact parser's diagnostic for an unknown surrogate pair.
          if syntax is Exact(_) && short.utf16_len() != 1 {
            raise CliError(
              kind=UnknownOption,
              option="",
              message="short option is not an ASCII character",
            )
          }
          let option = short.to_string()
          raise CliError(
            kind=UnknownOption,
            option~,
            message=if syntax is Exact(_) {
              "unknown short option"
            } else {
              "invalid option -- '" + option + "'"
            },
          )
        }
        if !spec.takes_value {
          if visit(spec, None) {
            return operands
          }
          continue
        }
        let start = offset + 1 + short.utf16_len()
        let value = if start < arg.length() &&
          (spec.allow_attached || syntax is Gnu(..)) {
          Some(arg[start:].to_owned())
        } else if spec.attached_only {
          None
        } else {
          guard args.get(index) is Some(value) else {
            if permissive {
              break
            }
            if syntax is Exact(_) {
              raise missing_value(spec)
            }
            let option = short.to_string()
            raise CliError(
              kind=MissingOptionValue,
              option~,
              message="option requires an argument -- '" + option + "'",
            )
          }
          index += 1
          Some(value)
        }
        if visit(spec, value) {
          return operands
        }
        break
      }
    }
  }
  operands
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
