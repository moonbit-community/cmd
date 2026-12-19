///|
pub async fn run_main() -> Unit {
  let argv = @env.args()[1:]
  if argv is ["--version"] {
    @stdio.stdout.write("tac \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(argv, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.write("tac: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.write(metadata_help())
    return
  }
  let value = parsed.last_value("separator").unwrap_or(DEFAULT_SEPARATOR)
  if parsed.contains("regex") && value.is_empty() {
    @stdio.stderr.write("tac: separator cannot be empty\n")
    @env.exit(1)
    return
  }
  let regex = try {
    if parsed.contains("regex") {
      Some(@bytere.compile(@bytere.argument(value), emacs=true))
    } else {
      None
    }
  } catch {
    @bytere.PatternError(message) => {
      let message = match message {
        "unmatched opening parenthesis" => "Unmatched ( or \\("
        "unmatched closing parenthesis" => "Unmatched ) or \\)"
        "unterminated bracket expression" => "Unmatched [, [^, [:, [., or [="
        "trailing backslash in regular expression" => "Trailing backslash"
        "invalid backreference" => "Invalid back reference"
        _ => message
      }
      @stdio.stderr.write("tac: " + message + "\n")
      @env.exit(1)
      return
    }
    error => {
      @stdio.stderr.write("tac: " + error.to_string() + "\n")
      @env.exit(1)
      return
    }
  }
  let separator = if value.is_empty() { b"\x00" } else { @utf8.encode(value) }
  let paths = if parsed.operands.is_empty() { ["-"] } else { parsed.operands }
  let before = parsed.contains("before")
  let mut status = 0
  for path in paths {
    let mut opened = path == "-"
    try {
      if path == "-" {
        reverse_spooled(@stdio.stdin, separator, before, regex~)
      } else {
        let file = @fs.open(path, mode=ReadOnly)
        opened = true
        defer file.close()
        let kind = file.kind()
        if kind is Directory {
          @stdio.stderr.write("tac: " + path + ": read error: Is a directory\n")
          status = 1
          continue
        }
        if kind is Regular && regex is None && has_extent(file, file.size()) {
          reverse_file(file, separator, before)
        } else {
          reverse_spooled(file, separator, before, regex~)
        }
      }
    } catch {
      error => {
        let message = error_message(error)
        if path == "-" {
          @stdio.stderr.write(
            "tac: 'standard input': read error: " +
            message +
            "\ntac: -: " +
            message +
            "\n",
          )
        } else if opened {
          @stdio.stderr.write(
            "tac: " + path + ": read error: " + message + "\n",
          )
        } else {
          @stdio.stderr.write(
            "tac: failed to open '" +
            path.replace_all(old="'", new="'\\''") +
            "' for reading: " +
            message +
            "\n",
          )
        }
        status = 1
      }
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}

///|
fn error_message(error : Error) -> String {
  match error {
    @os_error.OSError(code, ..) as error =>
      if error.is_ENOENT() {
        "No such file or directory"
      } else if error.is_EACCES() {
        "Permission denied"
      } else if error.is_ENOTDIR() {
        "Not a directory"
      } else if !@platform.is_windows() && code == 21 {
        "Is a directory"
      } else if !@platform.is_windows() && code == 9 {
        "Bad file descriptor"
      } else {
        error.to_string()
      }
    _ => error.to_string()
  }
}
