///|
async fn feed(
  reader : &@io.BinaryReader,
  session : @awk.Session,
  host : @streams.Host,
) -> Unit {
  let records = @stream.RecordReader::from_binary(reader)
  while records.next_batch() is Some(batch) {
    while batch.next() is Some(record) {
      let value = host.encoding.decode(record.data) catch {
        _ => raise Failure("invalid UTF-8 input")
      }
      session.feed(value)
      host.flush()
      if session.is_stopped() || session.should_skip_file() {
        return
      }
    }
  }
}

///|
async fn feed_files(
  session : @awk.Session,
  host : @streams.Host,
  exec : Bool,
) -> Unit {
  let mut had_file = false
  let mut i = 1
  while i < session.argument_count() && !session.is_stopped() {
    let path = session.argument(i)
    i += 1
    if path.is_empty() {
      continue
    }
    if !exec && assignment(path) is Some((key, value)) {
      session.assign(key, value)
      continue
    }
    let name = host.input_path(path)
    had_file = true
    session.begin_file(path)
    if path == "-" {
      feed(@stdio.stdin, session, host)
    } else {
      let file = @fs.open(name, mode=ReadOnly) catch {
        @os_error.OsError(NotFound, ..) =>
          raise Failure(
            "fatal: cannot open file `\{name}' for reading: No such file or directory",
          )
        @os_error.OsError(AccessDenied, ..) =>
          raise Failure(
            "fatal: cannot open file `\{name}' for reading: Permission denied",
          )
        err => raise err
      }
      defer file.close()
      feed(file, session, host)
    }
  }
  if !had_file && !session.is_stopped() {
    session.begin_file("-")
    feed(@stdio.stdin, session, host)
  }
}

///|
async fn execute(options : Invocation, host : @streams.Host) -> Int32 {
  let environment = match options.encoding {
    Utf8 => @env.get_env_vars()
    Bytewise => {
      let vars : Map[String, String] = Map([])
      for key, value in @env.get_env_vars() {
        vars[options.encoding.argument(key)] = options.encoding.argument(value)
      }
      vars
    }
  }
  let session = @awk.new_session(
    options.program,
    input_mode=if options.csv { "csv" } else { "" },
    environment~,
    arguments=["awk", ..options.operands],
    clock_seconds=@env.now().to_double() / 1000.0,
    input=Some(value => host.input(value)),
    io=Some(value => host.io(value)),
    output_sink=Some(value => host.output(value)),
  )
  defer session.close_input()
  defer session.close_io()
  let warned : Set[String] = Set([])
  for (key, value) in options.assignments {
    session.assign(key, options.encoding.argument(value))
    if options.csv {
      let group = match key {
        "RS" => "RS"
        "FS" | "FIELDWIDTHS" | "FPAT" => "FS/FIELDWIDTHS/FPAT"
        _ => continue
      }
      if !warned.contains(group) {
        @stdio.stderr.text.write(
          "awk: warning: assignment to \{group} has no effect when using --csv\n",
        )
        warned.insert(group)
      }
    }
  }
  let (separator, main_getline, redirect_stdin) = input_features(
    options.program,
  )
  let pull = options.csv ||
    separator ||
    main_getline ||
    redirect_stdin ||
    options.assignments.any(pair => pair.0 == "RS" || pair.0 == "INPUTMODE") ||
    (
      !options.exec &&
      options.operands.any(arg => {
        arg.has_prefix("RS=") || arg.has_prefix("INPUTMODE=")
      })
    )
  // The evaluator's pull reader interprets assignments in ARGV internally.
  if pull &&
    options.exec &&
    options.operands.any(arg => assignment(arg) is Some(_)) &&
    (session.needs_input() || main_getline) {
    raise Failure(
      "--exec cannot read assignment-shaped file names with CSV, custom RS or main getline",
    )
  }
  let stdin_operand = options.operands.all(arg => {
      arg.is_empty() || (!options.exec && assignment(arg) is Some(_))
    }) ||
    options.operands.contains("-") ||
    options.program.contains("ARGV")
  let early_stdin = (stdin_operand && main_getline) || redirect_stdin
  if early_stdin {
    host.stage_stdin(@stdio.stdin.read_all())
  }
  if options.trace {
    @stdio.stderr.text.write("awk: BEGIN\n")
  }
  session.begin()
  host.flush()
  if session.needs_input() && !session.is_stopped() {
    if pull {
      if stdin_operand && !early_stdin {
        host.stage_stdin(@stdio.stdin.read_all())
      }
      while session.advance() {
        host.flush()
      }
    } else {
      feed_files(session, host, options.exec)
    }
  }
  session.finish()
  host.flush()
  if options.trace {
    @stdio.stderr.text.write("awk: END (\{session.steps()} steps)\n")
  }
  if options.profile is Some(path) {
    write_listing(
      path,
      "# evaluator steps: \{session.steps()}\n" + options.program,
    )
  }
  session.exit_status()
}

///|
pub async fn run_main() -> Unit {
  let action = invocation(@env.args()[1:]) catch {
    err => {
      let message = match err {
        Failure(message) => message
        _ => err.to_string()
      }
      @stdio.stderr.text.write("awk: " + message + "\n")
      @env.exit(2)
    }
  }
  let options = match action {
    Copyright => {
      @stdio.stdout.text.write(
        "cli/awk is distributed under the Apache License 2.0.\n",
      )
      return
    }
    Listing(path, source) => {
      write_listing(path, source) catch {
        error => {
          @stdio.stderr.text.write("awk: \{error}\n")
          @env.exit(2)
        }
      }
      return
    }
    Messages(source) => {
      for line in source.split("\n") {
        let mut quoted = false
        let mut marked = false
        let mut escape = false
        let mut start = 0
        for index, ch in line {
          if escape {
            escape = false
            continue
          }
          if quoted && ch == '\\' {
            escape = true
            continue
          }
          if !quoted && ch == '#' {
            break
          }
          if ch == '"' {
            if quoted && marked {
              @stdio.stdout.text.write(
                "msgid \{line[start:index+1]}\nmsgstr \"\"\n\n",
              )
            } else if !quoted {
              marked = index > 0 && line[index - 1] == '_'
              start = index
            }
            quoted = !quoted
          }
        }
      }
      return
    }
    Help => {
      @stdio.stdout.text.write(metadata_help())
      return
    }
    Version => {
      @stdio.stdout.text.write("awk \{MODULE_VERSION}\n")
      return
    }
    Run(options) => options
  }
  let host = @streams.Host::new(
    encoding=options.encoding,
    sandbox?=options.sandbox,
  )
  let code = execute(options, host) catch {
    err => {
      host.flush()
      @stdio.stderr.text.write("awk: " + host.diagnostic(err) + "\n")
      2
    }
  }
  if code != 0 {
    @env.exit(code)
  }
}
