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
) -> @cli.ParsedArgs raise @cli.CliError {
  let order = []
  let occurrences : Map[String, Array[String?]] = Map([])
  let operands = @cli.scan_gnu_options(
    args,
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    (name, value) => {
      order.push(name)
      match occurrences.get(name) {
        Some(values) => values.push(value)
        None => occurrences[name] = [value]
      }
      name is ("help" | "version")
    },
  )
  { order, occurrences, operands, }
}

///|
fn script_location(scripts : Array[ScriptInput], offset : Int32) -> String {
  let mut i = 0
  let mut position = offset
  while i + 1 < scripts.length() && position > scripts[i].text.length() + 1 {
    position -= scripts[i].text.length() + 1
    i += 1
  }
  let script = scripts[i]
  let position = position.min(script.text.length())
  match script.origin {
    Expression(n) => "-e expression #\{n}, char \{position}"
    File(path) => {
      let line = 1 +
        script.text[:position].iter().filter(c => c == '\n').count()
      "file \{path} line \{line}"
    }
  }
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let parsed = parse_options(args)
  let scripts : Array[ScriptInput] = []
  let expressions = parsed.values("expression")
  let script_files = parsed.values("file")
  let mut e = 0
  let mut f = 0
  let mut end_of_options = Run
  let mut sandbox_from : Int32? = None
  for option in parsed.order {
    if option is ("help" | "version") {
      end_of_options = if option == "help" { Help } else { Version }
      break
    }
    if option == "sandbox" && sandbox_from is None {
      sandbox_from = Some(
        scripts
        .iter()
        .fold(init=0, (length, item) => length + item.text.length() + 1),
      )
    }
    if option == "expression" {
      scripts.push({
        origin: Expression(e + 1),
        text: @bytere.argument(expressions[e]),
      })
      e += 1
    }
    if option == "file" {
      let path = script_files[f]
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
      scripts.push({ origin: File(path), text: @bytere.text(bytes), })
      f += 1
    }
  }
  let files = parsed.operands
  if scripts.is_empty() && end_of_options is Run {
    guard !files.is_empty() else { fail("missing script") }
    scripts.push({
      origin: Expression(1),
      text: @bytere.argument(files.remove(0)),
    })
  }
  let source = scripts.iter().map(script => script.text).join("\n")
  let commands = @program.compile(
    source,
    parsed.contains("regexp-extended") || parsed.contains("extended"),
    list_width=list_width(parsed),
    sandbox_from?,
    complete=end_of_options is Run,
  ) catch {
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
  let runtime : Runtime = {
    previous: None,
    missing_newline: false,
    quit_status: None,
    delimiter: delimiter[0],
    output: @stream.BlockWriter::from_binary(@stdio.stdout),
  }
  async fn process(paths : Array[String]) -> Int32 {
    let input : Input = {
      paths,
      index: 0,
      path: "",
      file: None,
      reader: None,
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
    execute(commands, input, quiet, runtime)
    input.status
  }
  let mut status = 0
  if parsed.contains("separate") {
    for file in files {
      for command in commands {
        command.inside = command.first is Some(Number(0))
        command.closed = false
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
    @cli.CliError(message~, ..) => {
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
