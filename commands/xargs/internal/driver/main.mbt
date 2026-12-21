///|
priv suberror XargsError {
  XargsError(String)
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
  if parsed == 0 && option == "-P" {
    return @int.MAX_VALUE
  }
  if parsed <= 0 {
    raise XargsError("\{option} must be positive")
  }
  parsed
}

///|
fn command_size(program : String, values : Array[String]) -> Int64 {
  @process.argument_bytes(program) + @process.arguments_bytes(values)
}

///|
priv enum ChildOutcome {
  Exited(Int32)
  TerminalUnavailable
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
    TerminalUnavailable => 125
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
async fn run(args : ArrayView[String]) -> Int32 {
  if args is ["--version"] {
    @stdio.stdout.text.write("xargs \{MODULE_VERSION}\n")
    return 0
  }
  let mut delimiter : Int32? = None
  let mut interactive = false
  let mut open_tty = false
  let mut no_empty = false
  let mut verbose = false
  let mut argument_path = "-"
  let mut slot_variable : String? = None
  let mut strict_size = false
  let mut grouping = Unlimited
  let mut max_bytes = DEFAULT_MAX_CHARS
  let mut max_procs = DEFAULT_P
  let mut eof_string : String? = None
  let mut show_limits = false
  let mut i = 0
  while i < args.length() {
    let mut arg = args[i]
    if arg == "--" {
      i += 1
      break
    }
    if !arg.has_prefix("-") || arg == "-" {
      break
    }
    let mut j = 1
    while j + 1 < arg.length() {
      match arg[j] {
        '0' => delimiter = Some(0)
        'r' => no_empty = true
        't' => verbose = true
        'p' => interactive = true
        'o' => open_tty = true
        'x' => strict_size = true
        _ => break
      }
      j += 1
    }
    if j > 1 {
      arg = "-" + arg[j:].to_owned()
    }
    if metadata_option_matches("0", arg) {
      delimiter = Some(0)
    } else if metadata_option_matches("exit", arg) {
      strict_size = true
    } else if metadata_option_matches("arg-file", arg) ||
      arg.has_prefix("-a") ||
      arg.has_prefix("--arg-file=") {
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
          raise XargsError(
            "\{detail}\nTry 'xargs --help' for more information.",
          )
        }
        i += 1
        argument_path = path
      }
    } else if arg == "--process-slot-var" ||
      arg.has_prefix("--process-slot-var=") {
      let name = if arg == "--process-slot-var" {
        guard args.get(i + 1) is Some(name) else {
          raise XargsError(
            "option '--process-slot-var' requires an argument\nTry 'xargs --help' for more information.",
          )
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
        raise XargsError(message)
      }
      slot_variable = Some(name)
    } else if metadata_option_matches("open-tty", arg) {
      open_tty = true
    } else if metadata_option_matches("interactive", arg) {
      interactive = true
    } else if metadata_option_matches("delimiter", arg) {
      if i + 1 >= args.length() {
        raise XargsError(
          "option requires an argument -- 'd'\nTry 'xargs --help' for more information.",
        )
      }
      i += 1
      delimiter = Some(delimiter_byte(args[i]))
    } else if arg.has_prefix("--delimiter=") ||
      (arg.has_prefix("-d") && arg.length() > 2) {
      let value = if arg.has_prefix("--") {
        arg[12:].to_owned()
      } else {
        arg[2:].to_owned()
      }
      delimiter = Some(delimiter_byte(value))
    } else if metadata_option_matches("no-run-if-empty", arg) {
      no_empty = true
    } else if metadata_option_matches("verbose", arg) {
      verbose = true
    } else if metadata_option_matches("show-limits", arg) {
      show_limits = true
    } else if grouping_option(arg) is Some((flag, attached)) {
      let value = match (attached, flag) {
        (Some(value), _) => value
        (None, 'i') => "{}"
        (None, 'l') => "1"
        _ => {
          guard args.get(i + 1) is Some(value) else {
            raise XargsError("option requires an argument: -\{flag}")
          }
          i += 1
          value
        }
      }
      let next = if flag is ('I' | 'i') {
        Substitute(value)
      } else {
        let n = parse_positive(value, "-" + flag.to_string())
        if flag == 'n' {
          Arguments(n)
        } else {
          Lines(n)
        }
      }
      grouping = grouping.change(next, flag)
    } else if metadata_option_matches("max-chars", arg) {
      if i + 1 >= args.length() {
        raise XargsError("option requires an argument: -s")
      }
      i += 1
      max_bytes = parse_positive(args[i], "-s")
    } else if metadata_option_matches("P", arg) {
      if i + 1 >= args.length() {
        raise XargsError("option requires an argument: -P")
      }
      i += 1
      max_procs = parse_positive(args[i], "-P")
    } else if arg == "--eof" || arg.has_prefix("-e") {
      eof_string = if arg == "--eof" || arg == "-e" {
        None
      } else {
        Some(arg[2:].to_owned())
      }
    } else if metadata_option_matches("eof", arg) {
      if i + 1 >= args.length() {
        raise XargsError("option requires an argument: -E")
      }
      i += 1
      eof_string = Some(args[i])
    } else if arg.has_prefix("-E") && arg.length() > 2 {
      eof_string = Some(arg[2:].to_owned())
    } else if arg.has_prefix("--eof=") {
      eof_string = Some(arg[6:].to_owned())
    } else if arg.has_prefix("--max-chars=") {
      max_bytes = parse_positive(arg[12:].to_owned(), "-s")
    } else if arg.has_prefix("--max-procs=") {
      max_procs = parse_positive(arg[12:].to_owned(), "-P")
    } else if arg.length() > 2 &&
      arg.has_prefix("-") &&
      !arg.has_prefix("--") &&
      arg[1] is ('s' | 'P') {
      let option = arg[:2].to_owned()
      let value = parse_positive(arg[2:].to_owned(), option)
      if arg[1] == 's' {
        max_bytes = value
      } else {
        max_procs = value
      }
    } else if metadata_option_matches("help", arg) {
      @stdio.stdout.text.write(metadata_help())
      return 0
    } else {
      raise XargsError(
        @args.with_help_hint("xargs", "unsupported option: \{arg}"),
      )
    }
    i += 1
  }
  let command = args[i:]
  if eof_string == Some("") {
    eof_string = None
  }
  if delimiter is Some(_) && eof_string is Some(_) {
    @stdio.stderr.text.write(
      "xargs: warning: the -E option has no effect if -0 or -d is used.\n\n",
    )
    eof_string = None
  }
  let (program, prefix) = match command {
    [] => ("echo", [])
    [program, .. prefix] => (program, prefix.to_owned())
  }
  let prefix_bytes = command_size(program, prefix)
  if prefix_bytes > max_bytes.to_int64() {
    raise XargsError(
      "cannot fit single argument within argument list size limit",
    )
  }
  let device = if @async.platform is Windows { "CONIN$" } else { "/dev/tty" }
  let confirmation : @fs.File? = if interactive {
    Some(
      @fs.open(device, mode=ReadOnly) catch {
        _ => {
          @stdio.stderr.text.write(
            "xargs: unsupported capability: independent confirmation channel unavailable\n",
          )
          return 2
        }
      },
    )
  } else {
    None
  }
  defer (if confirmation is Some(file) { file.close() })
  if show_limits {
    @stdio.stdout.text.write("max-args-bytes: \{max_bytes}\n")
    return 0
  }
  let mode = input_mode(delimiter, grouping)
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
          raise XargsError("Cannot open input file \{path}: \{reason}")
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
    prefix_bytes,
    grouping,
    max_bytes: max_bytes.to_int64(),
    eof: eof_string,
    no_empty,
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
  let default_stdin : @async_process.ProcessInput = if argument_file is Some(_) ||
    open_tty {
    Inherit
  } else {
    let (input, writer) = @async_process.write_to_process()
    writer.close()
    Shared(input)
  }
  defer (if default_stdin is Shared(input) { input.close() })
  let active_slots : Set[Int32] = Set([])
  run_stream(
    batches,
    max_procs,
    arguments => {
      let tty = if open_tty {
        Some(
          @async_process.redirect_from_file(device) catch {
            error => {
              diagnose(
                "xargs: cannot open controlling terminal '\{device}': \{error}\n",
              )
              return TerminalUnavailable
            }
          },
        )
      } else {
        None
      }
      defer (if tty is Some(handle) { handle.close() })
      let child_stdin = match tty {
        Some(handle) => @async_process.ProcessInput::Shared(handle)
        None => default_stdin
      }
      run_child(
        program,
        arguments,
        context,
        verbose && confirmation is None,
        launch=spec => {
          guard slot_variable is Some(name) else {
            return @process.run(
              spec,
              stdin=child_stdin,
              no_console_window=!open_tty,
            )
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
            no_console_window=!open_tty,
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
  )
}

///|
pub async fn run_main() -> Unit {
  let status = run(@env.args()[1:]) catch {
    ArgvBytesBoundary => {
      @stdio.stderr.text.write(
        "xargs: unsupported capability: non-UTF-8 argument transport\n",
      )
      2
    }
    XargsError(message) => {
      @stdio.stderr.text.write("xargs: \{message}\n")
      1
    }
    error => {
      @stdio.stderr.text.write("xargs: input or execution failed: \{error}\n")
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
