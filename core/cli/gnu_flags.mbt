///|
priv enum PrefixMatch {
  Missing
  Unique(OptionSpec, StringView)
  Ambiguous(String, StringBuilder)
}

///|
/// Exact matches have already won. Only distinct canonical names conflict.
/// Build a list of alternatives only when a second meaning appears.
fn gnu_prefix(
  arg : String,
  name : StringView,
  specs : ArrayView[OptionSpec],
  exact_only : ArrayView[String],
) -> (OptionSpec, StringView) raise CliError {
  let mut found = Missing
  fn consider(spec : OptionSpec, spelling : StringView) {
    if !spelling.has_prefix(name) ||
      exact_only.any(item => item.has_prefix("--") && item[2:] == spelling) {
      return
    }
    match found {
      Missing => found = Unique(spec, spelling)
      Unique(first, initial) if first.name != spec.name => {
        let message = StringBuilder()
        message.write_string(
          "option '\{arg}' is ambiguous; possibilities: '--\{initial}' '--\{spelling}'",
        )
        found = Ambiguous(first.name, message)
      }
      Ambiguous(first, message) if first != spec.name =>
        message.write_string(" '--\{spelling}'")
      _ => ()
    }
  }
  for spec in specs {
    match spec.spellings {
      None => consider(spec, spec.name[:])
      Some(aliases) =>
        for key in aliases {
          if key.strip_prefix("--") is Some(spelling) {
            consider(spec, spelling)
          }
        }
    }
  }
  match found {
    Missing =>
      raise CliError(
        kind=UnknownOption,
        option=arg,
        message="unrecognized option '\{arg}'",
      )
    Unique(spec, spelling) => (spec, spelling)
    Ambiguous(_, message) =>
      raise CliError(kind=InvalidValue, option=arg, message=message.to_string())
  }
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
  scan(args, specs, Gnu(posix~, exact_only~, ignore_invalid~), on_operand?, (
    spec,
    value,
  ) => visit(spec.name, value))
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
