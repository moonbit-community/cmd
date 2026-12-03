///|
async fn run(args : ArrayView[String]) -> Int32 {
  let parsed = @cli.parse(args, option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return 0
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("sed \{MODULE_VERSION}\n")
    return 0
  }
  if parsed.contains("in-place") {
    @stdio.stderr.text.write(
      "sed: in-place editing requires preserving file ownership and mode\n",
    )
    return 1
  }
  let scripts : Array[String] = []
  let expressions = parsed.values("expression")
  let script_files = parsed.values("file")
  let mut e = 0
  let mut f = 0
  for option in parsed.order {
    if option == "expression" {
      scripts.push(@bytere.argument(expressions[e]))
      e += 1
    }
    if option == "file" {
      scripts.push(@bytere.text(@fs.read_binary(script_files[f])))
      f += 1
    }
  }
  let files = parsed.operands
  if scripts.is_empty() {
    guard !files.is_empty() else { fail("missing script") }
    scripts.push(@bytere.argument(files.remove(0)))
  }
  let source = scripts.join("\n")
  let commands = @program.compile(
    source,
    parsed.contains("regexp-extended") || parsed.contains("extended"),
  )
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
    quit: false,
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
  if !parsed.contains("separate") {
    return process(files)
  }
  let mut status = 0
  for file in files {
    for command in commands {
      command.inside = command.first is Some(Number(0))
      command.closed = false
    }
    status = status.max(process([file]))
    if runtime.quit {
      break
    }
  }
  status
}

///|
pub async fn run_main() -> Unit {
  let status = run(@env.args()[1:]) catch {
    @cli.CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("sed: \{message}: \{option}\n")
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
