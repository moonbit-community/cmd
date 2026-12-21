///|
/// Add a usage hint to a command-specific message before its final newline.
pub fn with_help_hint(command : String, message : String) -> String {
  message + "\nTry '\{command} --help' for more information."
}

///|
/// Format an exact-parser diagnostic for stderr, including the final newline.
/// Keep the spelling reported by the parser, including embedded newlines.
pub fn option_diagnostic(command : String, error : CliError) -> String {
  let CliError(kind~, option~, message~) = error
  let detail = "\{command}: \{message}: '\{option}'"
  if kind is UnknownOption {
    with_help_hint(command, detail) + "\n"
  } else {
    detail + "\n"
  }
}
