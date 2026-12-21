///|
// A child started in the matched directory must not search that directory
// implicitly for its executable.
fn check_exec_dir(option : String, program : String) -> Unit raise ParseError {
  if @platform.is_windows() {
    if program != ";" && !@path.Path(program).is_absolute() {
      raise ParseError("\{option} requires an absolute program path on Windows")
    }
  } else if @env.get_env_var("PATH") is Some(path) {
    for component in path.split(":") {
      if component.is_empty() || component == "." {
        raise ParseError(
          "The current directory is included in the PATH environment variable, which is insecure in combination with the \{option} action of find.  Please remove the current directory from your $PATH (that is, remove \".\", doubled colons, or leading or trailing colons)",
        )
      }
      if !component.has_prefix("/") {
        raise ParseError(
          "The relative path \{@quoting.locale_word(component.to_owned())} is included in the PATH environment variable, which is insecure in combination with the \{option} action of find.  Please remove that entry from $PATH",
        )
      }
    }
  }
  if program.contains("{}") {
    raise ParseError(
      "You may not use {} within the utility name for -execdir and -okdir, because this is a potential security problem.",
    )
  }
}

///|
fn Parser::parse_exec(
  self : Parser,
  option : String,
) -> Expression raise ParseError {
  let in_dir = option is ("-execdir" | "-okdir")
  let confirm = option is ("-ok" | "-okdir")
  if in_dir && self.peek() is Some(program) {
    check_exec_dir(option, program)
    self.ignore_race = false
  }
  let command : Array[String] = []
  let mut replacements = 0
  while self.peek() is Some(word) {
    self.pos += 1
    if word == ";" {
      guard !command.is_empty() else {
        raise ParseError("invalid argument `;' to `\{option}'")
      }
      return self.action(
        Exec(command, if confirm { Confirm } else { Each }, in_dir~),
      )
    }
    if word == "+" &&
      !confirm &&
      command.last() is Some(last) &&
      last.contains("{}") {
      if replacements > 1 {
        raise ParseError(
          "Only one instance of {} is supported with \{option} ... +",
        )
      }
      guard last == "{}" else {
        let usage = @quoting.locale_word(option + " ... {} +")
        raise ParseError(
          "In \{usage} the \{@quoting.locale_word("{}")} must appear by itself, but you specified \{@quoting.locale_word(last)}",
        )
      }
      // A batch always appends its paths after the fixed arguments.
      ignore(command.pop())
      return self.action(Exec(command, Batch(self.actions.length()), in_dir~))
    }
    if word.contains("{}") {
      replacements += 1
    }
    command.push(word)
  }
  raise ParseError("missing argument to `\{option}'")
}
