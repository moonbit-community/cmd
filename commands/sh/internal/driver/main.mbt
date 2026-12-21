///|
async fn drive_input(session : @shell.Session, interactive : Bool) -> Int32 {
  let mut continuation = false
  for ;; {
    if interactive {
      @stdio.stderr.text.write(session.prompt(continuation~))
    }
    let line = @shell.read_line(@stdio.stdin)
    guard line is Some(line) else {
      return match session.finish() {
        @shell.Exit(status) | @shell.Completed(status) => status
        @shell.NeedMoreInput => 2
      }
    }
    let result = session.feed(line) catch {
      @shell.ShellError(message) => {
        @stdio.stderr.text.write("sh: \{message}\n")
        if !interactive {
          return 2
        }
        @shell.Completed(2)
      }
      err => raise err
    }
    match result {
      @shell.NeedMoreInput => continuation = true
      @shell.Completed(_) => continuation = false
      @shell.Exit(status) => return status
    }
  }
}

///|
priv enum Source {
  StandardInput
  Command(String)
  Script(String)
}

///|
async fn run(raw : Array[String]) -> Int32 {
  let arguments = raw[1:]
  match arguments {
    ["--version"] => {
      @stdio.stdout.text.write("sh \{MODULE_VERSION}\n")
      return 0
    }
    ["--help"] => {
      @stdio.stdout.text.write(metadata_help())
      return 0
    }
    _ => ()
  }
  let mut index = 0
  let mut interactive = false
  let mut stdin_script = false
  let mut inline_source = false
  let flags : Set[@shell.OptionFlag] = Set([])
  while index < arguments.length() {
    let argument = arguments[index]
    if argument == "--" {
      index += 1
      break
    }
    guard argument.length() > 1 && argument[0] is ('-' | '+') else { break }
    let enable = argument[0] == '-'
    index += 1
    for letter in argument[1:] {
      match letter {
        'c' => inline_source = enable
        's' => stdin_script = enable
        'i' => interactive = enable
        _ => {
          let name = if letter == 'o' {
            guard arguments.get(index) is Some(name) else {
              @stdio.stderr.text.write("sh: -o requires an option name\n")
              return 2
            }
            index += 1
            name
          } else {
            letter.to_string()
          }
          guard @shell.OptionFlag::parse(name) is Some(flag) else {
            @stdio.stderr.text.write(
              @args.with_help_hint("sh", "sh: unsupported option '\{argument}'") +
              "\n",
            )
            return 2
          }
          if enable {
            flags.insert(flag)
          } else {
            flags.remove(flag)
          }
        }
      }
    }
  }
  let rest = arguments[index:]
  let (source, name, positional) = if inline_source {
    guard rest is [text, .. params] else {
      @stdio.stderr.text.write("sh: -c requires a command string\n")
      return 2
    }
    match params {
      [] => (Command(text), "sh", [])
      [name, .. args] => (Command(text), name, args.to_owned())
    }
  } else if !stdin_script && rest is [path, .. args] {
    (
      if path == "-" {
        StandardInput
      } else {
        Script(path)
      },
      path,
      args.to_owned(),
    )
  } else {
    let invocation = @path.Path(raw.get(0).unwrap_or("sh")).basename()
    let name = match invocation {
      [.. name, .. ".exe"] | [.. name, .. ".wasm"] => name
      _ => invocation
    }
    (StandardInput, name.to_owned(), rest.to_owned())
  }
  let session = @shell.Session::new(
    name~,
    args=positional,
    interactive~,
    options=flags.to_array(),
  )
  if interactive {
    session.load_startup() catch {
      err => @stdio.stderr.text.write("sh: startup: \{err}\n")
    }
  }
  match source {
    Command(text) => session.run(text)
    Script(path) => session.run(@fs.read_text(path))
    StandardInput => drive_input(session, interactive)
  }
}

///|
pub async fn run_main() -> Unit {
  let status = run(@env.args()) catch {
    @shell.ShellError(message) => {
      @stdio.stderr.text.write("sh: \{message}\n")
      2
    }
    err => {
      @stdio.stderr.text.write("sh: \{err}\n")
      2
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
