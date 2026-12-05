///|
priv suberror ArgumentError {
  ArgumentError(String, Int32)
}

///|
fn parse_arguments(
  args : ArrayView[String],
) -> @cli.ParsedArgs raise ArgumentError {
  let order = []
  let occurrences : Map[String, Array[String?]] = Map([])
  let record = (name : String, value : String?) => {
    order.push(name)
    match occurrences.get(name) {
      Some(values) => values.push(value)
      None => occurrences[name] = [value]
    }
  }
  let mut invalid = None
  let operands = @cli.scan_gnu_options(
    args,
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    exact_only=[
      "--one", "--columns", "--across", "--commas", "--sort-time", "--access-time",
      "--change-time", "--sort-size", "--no-dereference", "--quote",
    ],
    (name, value) => {
      if name == "zero" {
        record("literal", None)
        record("show-control-chars", None)
        record("color", Some("never"))
        record("one", None)
      }
      if name is ("color" | "hyperlink" | "classify-when") {
        let option = if name == "classify-when" {
          "--classify"
        } else {
          "--" + name
        }
        let when = @cli.gnu_choice(option, value.unwrap_or("always"), [
          ["always", "yes", "force"],
          ["never", "no", "none"],
          ["auto", "tty", "if-tty"],
        ]) catch {
          @cli.CliError(message~, ..) => {
            invalid = Some(
              (
                "ls: " + message + "\nTry 'ls --help' for more information.\n",
                1,
              ),
            )
            return true
          }
        }
        let enabled = when == "always" ||
          (
            when == "auto" &&
            @platform.terminal_output_enabled(IfTerminal, Stdout)
          )
        if name == "classify-when" {
          if enabled {
            record("classify", None)
          }
        } else {
          record(name, Some(if enabled { "always" } else { "never" }))
        }
        return false
      }
      if value is Some(text) &&
        invalid_display_value(name, text) is Some(problem) {
        invalid = Some(problem)
        return true
      }
      record(name, value)
      name == "help" || name == "version"
    },
  ) catch {
    @cli.CliError(message~, ..) =>
      raise ArgumentError(
        "ls: " + message + "\nTry 'ls --help' for more information.\n",
        2,
      )
  }
  if invalid is Some((message, status)) {
    raise ArgumentError(message, status)
  }
  { order, occurrences, operands, }
}

///|
fn invalid_time_style(input : String) -> String? {
  let mut style = input[:]
  if style.has_prefix("posix-") {
    let locale = for key in ["LC_ALL", "LC_TIME", "LANG"] {
      if @env.get_env_var(key) is Some(value) && value != "" {
        break value
      }
    } nobreak {
      "C"
    }
    if locale == "C" || locale == "POSIX" {
      return None
    }
    while style.has_prefix("posix-") {
      style = style[6:]
    }
  }
  if style is ['+', .. format] {
    if format.find("\n") is Some(first) && format[first + 1:].contains("\n") {
      return Some(
        "ls: invalid time style format " +
        @quoting.locale_word(format.to_owned()) +
        "\n",
      )
    }
    return None
  }
  let names = ["full-iso", "long-iso", "iso", "locale"]
  let matches = names.filter(name => name.has_prefix(style))
  if matches.length() == 1 {
    return None
  }
  let problem = if matches.is_empty() { "invalid" } else { "ambiguous" }
  Some(
    "ls: " +
    problem +
    " argument " +
    @quoting.locale_word(style.to_owned()) +
    " for " +
    @quoting.locale_word("time style") +
    "\nValid arguments are:\n  - [posix-]full-iso\n  - [posix-]long-iso\n  - [posix-]iso\n  - [posix-]locale\n  - +FORMAT (e.g., +%H:%M) for a 'date'-style format\nTry 'ls --help' for more information.\n",
  )
}
