///|
priv enum ScriptOrigin {
  Expression(Int32)
  File(String)
}

///|
priv struct ScriptInput {
  origin : ScriptOrigin
  text : String
}

///|
priv enum EndOfOptions {
  Run
  Help
  Version
  UnreadableScript(String, String)
}

///|
fn parse_options(
  args : ArrayView[String],
  posix~ : Bool,
) -> @args.ParsedArgs raise @args.CliError {
  let order = []
  let occurrences : Map[String, Array[String?]] = Map([])
  let operands = @args.scan_gnu_options(args, option_specs(), posix~, (
    name,
    value,
  ) => {
    order.push(name)
    match occurrences.get(name) {
      Some(values) => values.push(value)
      None => occurrences[name] = [value]
    }
    name is ("help" | "version")
  })
  { order, occurrences, operands, }
}

///|
fn script_location(
  scripts : Array[ScriptInput],
  offset : Int32,
  finished~ : Bool = false,
) -> String {
  let mut i = 0
  let mut position = offset
  while i + 1 < scripts.length() && position > scripts[i].text.length() + 1 {
    position -= scripts[i].text.length() + 1
    i += 1
  }
  let script = scripts[i]
  let position = position.min(script.text.length())
  match script.origin {
    Expression(n) =>
      "-e expression #\{n}, char \{if finished { 0 } else { position }}"
    File(path) => {
      let line = 1 +
        script.text[:position].iter().filter(c => c == '\n').count()
      "file \{path} line \{line}"
    }
  }
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let posix = @env.get_env_var("POSIXLY_CORRECT") is Some(_)
  let parsed = parse_options(args, posix~)
  let scripts : Array[ScriptInput] = []
  let sections : Array[@program.Section] = []
  let mut mode : @program.Mode = if posix { PosixCorrect } else { Gnu }
  let mut extended = false
  let mut sandbox = false
  fn append_script(origin : ScriptOrigin, text : String) -> Unit {
    let start = if sections.last() is Some(prev) { prev.end + 1 } else { 0 }
    scripts.push({ origin, text, })
    sections.push({ end: start + text.length(), mode, extended, sandbox, })
  }
  let mut expression = 0
  let mut end_of_options = Run
  for (option, value) in parsed.ordered_options() {
    match option {
      "help" | "version" => {
        end_of_options = if option == "help" { Help } else { Version }
        break
      }
      "sandbox" => sandbox = true
      "posix" => mode = Posix
      "regexp-extended" | "extended" => extended = true
      "expression" => {
        expression += 1
        append_script(Expression(expression), @bytere.argument(value.unwrap()))
      }
      "file" => {
        let path = value.unwrap()
        let bytes = if path == "-" {
          @stdio.stdin.read_all()
        } else {
          @fs.read_binary(path) catch {
            err => {
              end_of_options = UnreadableScript(path, file_error_message(err))
              break
            }
          }
        }
        append_script(File(path), @bytere.text(bytes))
      }
      _ => ()
    }
  }
  let files = parsed.operands
  if scripts.is_empty() && end_of_options is Run {
    guard !files.is_empty() else { fail("missing script") }
    append_script(Expression(1), @bytere.argument(files.remove(0)))
  }
  let source = scripts.iter().map(script => script.text).join("\n")
  let commands = @program.compile(
    source,
    sections~,
    complete=end_of_options is Run,
  ) catch {
    @program.UnclosedGroup(offset) => {
      @stdio.stderr.text.write(
        "sed: " +
        script_location(scripts, offset, finished=true) +
        ": unmatched `{'\n",
      )
      return 1
    }
    @program.ScriptError(offset~, message~) => {
      @stdio.stderr.text.write(
        "sed: " + script_location(scripts, offset) + ": " + message + "\n",
      )
      return 1
    }
    err => raise err
  }
  match end_of_options {
    Help => {
      @stdio.stdout.text.write(metadata_help())
      return 0
    }
    Version => {
      @stdio.stdout.text.write("sed \{MODULE_VERSION}\n")
      return 0
    }
    UnreadableScript(path, reason) => {
      @stdio.stderr.text.write("sed: couldn't open file \{path}: \{reason}\n")
      return 4
    }
    Run => ()
  }
  if parsed.contains("in-place") {
    @stdio.stderr.text.write(
      "sed: in-place editing requires preserving file ownership and mode\n",
    )
    return 1
  }
  let quiet = parsed.contains("quiet") ||
    parsed.contains("silent") ||
    source.has_prefix("#n")
  if files.is_empty() {
    files.push("-")
  }
  let delimiter = if parsed.contains("null-data") { b"\x00" } else { b"\n" }
  let output = @stream.BlockWriter::from_binary(@stdio.stdout)
  let runtime : Runtime = {
    list_width: list_width(parsed),
    posix_eof: !(mode is Gnu),
    trace: if parsed.contains("debug") {
      Some(Trace::start(commands, output))
    } else {
      None
    },
    previous: None,
    missing_newline: false,
    quit_status: None,
    delimiter: delimiter[0],
    output,
  }
  async fn process(paths : Array[String]) -> Int32 {
    let input : Input = {
      paths,
      index: 0,
      path: "",
      source: None,
      buffer: b"",
      delimiter,
      read_size: if parsed.contains("unbuffered") {
        1
      } else {
        @stream.chunk_size
      },
      position: 0,
      number: 0,
      status: 0,
      output: runtime.output,
    }
    defer input.close()
    execute(commands, input, quiet, runtime) catch {
      @program.SedError(message) => {
        // Runtime regex errors use the position after the final script.
        let location = script_location(
          scripts,
          source.length() + 1,
          finished=true,
        )
        fail(location + ": " + message)
      }
      err => raise err
    }
    input.status
  }
  let mut status = 0
  if parsed.contains("separate") {
    for file in files {
      for command in commands {
        command.range = @program.RangeState::initial(command.first)
      }
      status = status.max(process([file]))
      if runtime.quit_status is Some(_) {
        break
      }
    }
  } else {
    status = process(files)
  }
  if status == 0 {
    runtime.quit_status.unwrap_or(0)
  } else {
    status
  }
}

///|
pub async fn run_main() -> Unit {
  let status = run(@env.args()[1:]) catch {
    @args.CliError::CliError(kind=UnknownOption, message~, ..) => {
      @stdio.stderr.text.write(
        "sed: " + @args.with_help_hint("sed", message) + "\n",
      )
      1
    }
    @args.CliError::CliError(message~, ..) => {
      @stdio.stderr.text.write("sed: \{message}\n")
      1
    }
    @program.SedLabelError(message) => {
      @stdio.stderr.text.write("sed: \{message}\n")
      4
    }
    @program.SedError(message) | @bytere.PatternError(message) => {
      @stdio.stderr.text.write("sed: \{message}\n")
      1
    }
    err => {
      @stdio.stderr.text.write("sed: \{err}\n")
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
