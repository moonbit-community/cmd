///|
fn is_space(value : Char) -> Bool {
  value == ' ' || value == '\t' || value == '\n' || value == '\r'
}

///|
priv suberror XargsError {
  XargsError(String)
}

///|
fn push_word(result : Array[String], word : String) -> Unit {
  result.push(word)
}

///|
fn parse_words(text : String) -> Array[String] raise XargsError {
  let result : Array[String] = []
  let current = StringBuilder()
  let mut quote : Char? = None
  let mut escaped = false
  let mut word_started = false
  for char in text {
    if escaped {
      current.write_char(char)
      escaped = false
      word_started = true
    } else if char == '\\' && quote != Some('\'') {
      escaped = true
      word_started = true
    } else {
      match quote {
        Some(delimiter) =>
          if char == delimiter {
            quote = None
          } else {
            current.write_char(char)
          }
        None =>
          if char == '\'' || char == '"' {
            quote = Some(char)
            word_started = true
          } else if is_space(char) {
            if word_started {
              push_word(result, current.to_string())
              current.reset()
              word_started = false
            }
          } else {
            current.write_char(char)
            word_started = true
          }
      }
    }
  }
  if escaped {
    raise XargsError("input ends with an unmatched backslash")
  }
  if quote is Some(delimiter) {
    raise XargsError("input contains an unmatched '\'\{delimiter}\' quote")
  }
  if word_started {
    push_word(result, current.to_string())
  }
  result
}

///|
fn replace_arguments(
  arguments : Array[String],
  marker : String,
  value : String,
) -> Array[String] {
  arguments.map(argument => argument.replace_all(old=marker, new=value))
}

///|
fn child_status(status : Int32) -> Int32 {
  if status == 0 {
    0
  } else if status == 255 {
    124
  } else if status < 0 {
    125
  } else {
    123
  }
}

///|
fn parse_positive(value : String, option : String) -> Int32 raise XargsError {
  let parsed = @string.parse_int(value) catch {
    _ => raise XargsError("invalid value for \{option}: '\{value}'")
  }
  if parsed <= 0 {
    raise XargsError("\{option} must be positive")
  }
  parsed
}

///|
async fn parse_positive_or_exit(value : String, option : String) -> Int32? {
  try parse_positive(value, option) catch {
    XargsError(message) => {
      @stdio.stderr.text.write("xargs: \{message}\n")
      @env.exit(1)
      None
    }
  } noraise {
    parsed => Some(parsed)
  }
}

///|
fn command_size(prefix : Array[String], values : Array[String]) -> Int64 {
  @process.arguments_bytes(prefix) + @process.arguments_bytes(values)
}

///|
priv enum ChildOutcome {
  Exited(Int32)
  FailedToLaunch(@process.LaunchFailure)
}

///|
async fn run_child(
  program : String,
  arguments : Array[String],
  context : @process.ExecutionContext,
  verbose : Bool,
  launch~ : async (@process.ChildSpec) -> Int32 = spec => @process.run(spec),
  diagnose~ : async (String) -> Unit = text => @stdio.stderr.text.write(text),
) -> ChildOutcome {
  if verbose {
    let command_line = program + " " + arguments.join(" ") + "\n"
    diagnose(command_line)
  }
  let code = launch(@process.child(program, arguments, context~)) catch {
    err => {
      diagnose("xargs: cannot run '\{program}': \{err}\n")
      return FailedToLaunch(
        match err {
          @os_error.OsError(NotFound, ..) => CommandNotFound
          _ => CommandNotInvokable
        },
      )
    }
  }
  Exited(code)
}

///|
fn combine_status(current : Int32, child : ChildOutcome) -> Int32 {
  let mapped = match child {
    Exited(status) => child_status(status)
    FailedToLaunch(failure) => @process.launch_failure_status(failure)
  }
  if mapped == 125 || current == 125 {
    125
  } else if mapped == 124 || current == 124 {
    124
  } else if mapped == 127 || current == 127 {
    127
  } else if mapped == 126 || current == 126 {
    126
  } else if mapped == 123 || current == 123 {
    123
  } else {
    0
  }
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args.length() == 1 && metadata_args[0] == "--version" {
    @stdio.stdout.text.write("xargs \{MODULE_VERSION}\n")
    return
  }
  let mut args = @env.args()[1:].to_owned()
  let mut delimiter : Int32? = None
  let mut interactive = false
  let mut run_empty = false
  let mut verbose = false
  let mut argument_path = "-"
  let mut slot_variable : String? = None
  let mut strict_size = false
  let mut max_args = 0
  let mut max_lines = 0
  let mut max_bytes = DEFAULT_MAX_CHARS
  let mut max_procs = DEFAULT_P
  let mut replace : String? = None
  let mut eof_string : String? = None
  let mut show_limits = false
  let command : Array[String] = []
  let mut options = true
  let mut i = 0
  while i < args.length() {
    let arg = args[i]
    if options &&
      arg.length() > 2 &&
      arg.has_prefix("-") &&
      !arg.has_prefix("--") &&
      arg[1] is ('0' | 'r' | 't' | 'p' | 'x') {
      args = args[:i].to_owned() +
        ["-" + arg[1:2].to_owned(), "-" + arg[2:].to_owned()] +
        args[i + 1:].to_owned()
      continue
    }
    if options && arg == "--" {
      options = false
    } else if options && metadata_option_matches("0", arg) {
      delimiter = Some(0)
    } else if options && metadata_option_matches("exit", arg) {
      strict_size = true
    } else if options &&
      (
        metadata_option_matches("arg-file", arg) ||
        arg.has_prefix("-a") ||
        arg.has_prefix("--arg-file=")
      ) {
      if arg.has_prefix("--arg-file=") {
        argument_path = arg[11:].to_owned()
      } else if arg.has_prefix("-a") && arg.length() > 2 {
        argument_path = arg[2:].to_owned()
      } else {
        guard args.get(i + 1) is Some(path) else {
          let detail = if arg == "-a" {
            "option requires an argument -- 'a'"
          } else {
            "option '--arg-file' requires an argument"
          }
          @stdio.stderr.text.write(
            "xargs: \{detail}\nTry 'xargs --help' for more information.\n",
          )
          @env.exit(1)
          return
        }
        i += 1
        argument_path = path
      }
    } else if options &&
      (arg == "--process-slot-var" || arg.has_prefix("--process-slot-var=")) {
      let name = if arg == "--process-slot-var" {
        guard args.get(i + 1) is Some(name) else {
          @stdio.stderr.text.write(
            "xargs: option '--process-slot-var' requires an argument\nTry 'xargs --help' for more information.\n",
          )
          @env.exit(1)
          return
        }
        i += 1
        name
      } else {
        arg[19:].to_owned()
      }
      if name.is_empty() || name.contains("=") {
        let message = if name.is_empty() {
          "failed to unset environment variable : Invalid argument"
        } else {
          "option --process-slot-var may not be set to a value which includes `='"
        }
        @stdio.stderr.text.write("xargs: \{message}\n")
        @env.exit(1)
        return
      }
      slot_variable = Some(name)
    } else if options && metadata_option_matches("interactive", arg) {
      interactive = true
    } else if options && metadata_option_matches("delimiter", arg) {
      if i + 1 >= args.length() {
        @stdio.stderr.text.write(
          "xargs: option requires an argument -- 'd'\nTry 'xargs --help' for more information.\n",
        )
        @env.exit(1)
        return
      }
      i += 1
      guard delimiter_or_exit(args[i]) is Some(value) else { return }
      delimiter = Some(value)
    } else if options &&
      (
        arg.has_prefix("--delimiter=") ||
        (arg.has_prefix("-d") && arg.length() > 2)
      ) {
      let value = if arg.has_prefix("--") {
        arg[12:].to_owned()
      } else {
        arg[2:].to_owned()
      }
      guard delimiter_or_exit(value) is Some(value) else { return }
      delimiter = Some(value)
    } else if options && metadata_option_matches("no-run-if-empty", arg) {
      run_empty = true
    } else if options && metadata_option_matches("verbose", arg) {
      verbose = true
    } else if options && metadata_option_matches("show-limits", arg) {
      show_limits = true
    } else if options && metadata_option_matches("max-args", arg) {
      if i + 1 >= args.length() {
        @stdio.stderr.text.write("xargs: option requires an argument: -n\n")
        @env.exit(1)
        return
      }
      i += 1
      guard parse_positive_or_exit(args[i], "-n") is Some(value) else { return }
      max_args = value
    } else if options && metadata_option_matches("max-lines", arg) {
      if i + 1 >= args.length() {
        @stdio.stderr.text.write("xargs: option requires an argument: -L\n")
        @env.exit(1)
        return
      }
      i += 1
      guard parse_positive_or_exit(args[i], "-L") is Some(value) else { return }
      max_lines = value
    } else if options && metadata_option_matches("max-chars", arg) {
      if i + 1 >= args.length() {
        @stdio.stderr.text.write("xargs: option requires an argument: -s\n")
        @env.exit(1)
        return
      }
      i += 1
      guard parse_positive_or_exit(args[i], "-s") is Some(value) else { return }
      max_bytes = value
    } else if options && metadata_option_matches("P", arg) {
      if i + 1 >= args.length() {
        @stdio.stderr.text.write("xargs: option requires an argument: -P\n")
        @env.exit(1)
        return
      }
      i += 1
      guard parse_positive_or_exit(args[i], "-P") is Some(value) else { return }
      max_procs = value
    } else if options && (arg == "--eof" || arg.has_prefix("-e")) {
      eof_string = if arg == "--eof" || arg == "-e" {
        None
      } else {
        Some(arg[2:].to_owned())
      }
    } else if options && metadata_option_matches("eof", arg) {
      if i + 1 >= args.length() {
        @stdio.stderr.text.write("xargs: option requires an argument: -E\n")
        @env.exit(1)
        return
      }
      i += 1
      eof_string = Some(args[i])
    } else if options && arg.has_prefix("-E") && arg.length() > 2 {
      eof_string = Some(arg[2:].to_owned())
    } else if options && arg.has_prefix("--eof=") {
      eof_string = Some(arg[6:].to_owned())
    } else if options && metadata_option_matches("replace", arg) {
      if i + 1 >= args.length() {
        @stdio.stderr.text.write("xargs: option requires an argument: \{arg}\n")
        @env.exit(1)
        return
      }
      i += 1
      replace = Some(args[i])
    } else if options && arg.has_prefix("--replace=") {
      replace = Some(arg[10:].to_owned())
    } else if options && arg.has_prefix("-I") && arg.length() > 2 {
      replace = Some(arg[2:].to_owned())
    } else if options && arg.has_prefix("--max-args=") {
      guard parse_positive_or_exit(arg[11:].to_owned(), "-n") is Some(value) else {
        return
      }
      max_args = value
    } else if options && arg.has_prefix("--max-lines=") {
      guard parse_positive_or_exit(arg[12:].to_owned(), "-L") is Some(value) else {
        return
      }
      max_lines = value
    } else if options && arg.has_prefix("--max-chars=") {
      guard parse_positive_or_exit(arg[12:].to_owned(), "-s") is Some(value) else {
        return
      }
      max_bytes = value
    } else if options && arg.has_prefix("--max-procs=") {
      guard parse_positive_or_exit(arg[12:].to_owned(), "-P") is Some(value) else {
        return
      }
      max_procs = value
    } else if options &&
      arg.length() > 2 &&
      arg.has_prefix("-") &&
      !arg.has_prefix("--") &&
      arg[1] is ('n' | 'L' | 's' | 'P') {
      let option = arg[:2].to_owned()
      guard parse_positive_or_exit(arg[2:].to_owned(), option) is Some(value) else {
        return
      }
      match arg[1] {
        'n' => max_args = value
        'L' => max_lines = value
        's' => max_bytes = value
        _ => max_procs = value
      }
    } else if options && metadata_option_matches("help", arg) {
      @stdio.stdout.text.write(metadata_help())
      return
    } else if options && arg.has_prefix("-") && arg != "-" {
      let mut valid = true
      for flag in arg[1:] {
        match flag {
          '0' => delimiter = Some(0)
          'r' => run_empty = true
          't' => verbose = true
          _ => valid = false
        }
      }
      if !valid {
        @stdio.stderr.text.write("xargs: unsupported option: \{arg}\n")
        @env.exit(1)
        return
      }
    } else {
      command.push(arg)
      options = false
    }
    i += 1
  }
  if eof_string == Some("") {
    eof_string = None
  }
  if delimiter is Some(_) && eof_string is Some(_) {
    @stdio.stderr.text.write(
      "xargs: warning: the -E option has no effect if -0 or -d is used.\n\n",
    )
    eof_string = None
  }
  let program = if command.is_empty() { "echo" } else { command[0] }
  let prefix : Array[String] = if command.is_empty() {
    []
  } else {
    command[1:].to_owned()
  }
  if command_size([program], prefix) > max_bytes.to_int64() {
    @stdio.stderr.text.write(
      "xargs: cannot fit single argument within argument list size limit\n",
    )
    @env.exit(1)
    return
  }
  let confirmation : @fs.File? = if interactive {
    let device = if @async.platform is Windows { "CONIN$" } else { "/dev/tty" }
    Some(
      @fs.open(device, mode=ReadOnly) catch {
        _ => {
          @stdio.stderr.text.write(
            "xargs: unsupported capability: independent confirmation channel unavailable\n",
          )
          @env.exit(2)
          return
        }
      },
    )
  } else {
    None
  }
  defer (if confirmation is Some(file) { file.close() })
  if show_limits {
    @stdio.stdout.text.write("max-args-bytes: \{max_bytes}\n")
    return
  }
  let mode : InputMode = match delimiter {
    Some(byte) => Delimited(if byte >= 128 { byte - 256 } else { byte })
    None => if replace is Some(_) || max_lines > 0 { Lines } else { Words }
  }
  let argument_file = if argument_path == "-" {
    None
  } else {
    Some(
      @fs.open(argument_path, mode=ReadOnly) catch {
        error => {
          let reason = match error {
            @os_error.OsError(NotFound, ..) => "No such file or directory"
            @os_error.OsError(NotDirectory, ..) => "Not a directory"
            @os_error.OsError(AccessDenied, ..) => "Permission denied"
            _ => error.to_string()
          }
          let path = @quoting.locale_quote(@utf8.encode(argument_path)[:])
          @stdio.stderr.text.write(
            "xargs: Cannot open input file \{path}: \{reason}\n",
          )
          @env.exit(1)
          return
        }
      },
    )
  }
  defer (if argument_file is Some(file) { file.close() })
  let reader : &@io.BinaryReader = match argument_file {
    Some(file) => file as &@io.BinaryReader
    None => @stdio.stdin as &@io.BinaryReader
  }
  let batches : BatchReader = {
    input: ItemReader::new(reader, mode, max_bytes),
    strict_size,
    program,
    prefix,
    prefix_bytes: @process.argument_bytes(program) +
    @process.arguments_bytes(prefix),
    max_args,
    max_lines,
    max_bytes: max_bytes.to_int64(),
    replace,
    eof: eof_string,
    no_empty: run_empty,
    pending: None,
    emitted: false,
  }
  let context = @process.ExecutionContext::current()
  let diagnostic_slot = @semaphore.Semaphore(1)
  let diagnose : async (String) -> Unit = text => {
    diagnostic_slot.acquire()
    defer diagnostic_slot.release()
    @stdio.stderr.text.write(text)
  }
  let child_stdin : @async_process.ProcessInput = if argument_file is Some(_) {
    Inherit
  } else {
    let (input, writer) = @async_process.write_to_process()
    writer.close()
    Shared(input)
  }
  defer (if child_stdin is Shared(input) { input.close() })
  let active_slots : Set[Int32] = Set([])
  let status = run_stream(
    batches,
    max_procs,
    arguments => {
      run_child(
        program,
        arguments,
        context,
        verbose && confirmation is None,
        launch=spec => {
          guard slot_variable is Some(name) else {
            return @process.run(spec, stdin=child_stdin)
          }
          let mut slot = 0
          while active_slots.contains(slot) {
            slot += 1
          }
          active_slots.insert(slot)
          defer active_slots.remove(slot)
          let env = spec.context.env.copy()
          env[name] = slot.to_string()
          @process.run(
            { ..spec, context: { ..spec.context, env, }, },
            stdin=child_stdin,
          )
        },
        diagnose~,
      )
    },
    approve=arguments => {
      match confirmation {
        Some(channel) => confirm_batch(channel, program, arguments, diagnose~)
        None => true
      }
    },
  ) catch {
    ArgvBytesBoundary => {
      @stdio.stderr.text.write(
        "xargs: unsupported capability: non-UTF-8 argument transport\n",
      )
      @env.exit(2)
      return
    }
    XargsError(message) => {
      @stdio.stderr.text.write("xargs: \{message}\n")
      @env.exit(1)
      return
    }
    error => {
      @stdio.stderr.text.write("xargs: input or execution failed: \{error}\n")
      @env.exit(1)
      return
    }
  }
  if status != 0 {
    @env.exit(status)
    return
  }
}
