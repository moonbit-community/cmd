///|
priv enum ErrorMode {
  Traditional
  Warn
  WarnNoPipe
  Exit
  ExitNoPipe
}

///|
priv struct Sink {
  name : String
  writer : &@io.BinaryWriter
  mut active : Bool
}

///|
fn pipe_error(error : Error) -> Bool {
  match @stream.transport_cause(error) {
    @io.PipeClosed => true
    @os_error.OsError(_, raw_code=code, ..) =>
      if @async.platform is Windows {
        code == 109 || code == 232
      } else {
        code == 32
      }
    _ => false
  }
}

///|
fn error_text(error : Error) -> String {
  let error = @stream.transport_cause(error)
  if pipe_error(error) {
    return "Broken pipe"
  }
  match error {
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    @os_error.OsError(_, raw_code=code, ..) if !(@async.platform is Windows) =>
      match code {
        9 => "Bad file descriptor"
        21 => "Is a directory"
        28 => "No space left on device"
        _ => error.to_string()
      }
    _ => error.to_string()
  }
}

///|
async fn open_error_text(path : String, error : Error) -> String {
  let kind = @fs.kind(path) catch { _ => Unknown }
  if kind is Directory {
    "Is a directory"
  } else {
    error_text(error)
  }
}

///|
fn diagnostic_name(name : String) -> String {
  if !name.is_empty() &&
    name
    .iter()
    .all(c => {
      c
      is ('a'..<='z'
      | 'A'..<='Z'
      | '0'..<='9'
      | '_'
      | '-'
      | '.'
      | '/'
      | ':'
      | '+')
    }) {
    name
  } else {
    "'" + name.replace_all(old="'", new="'\\''") + "'"
  }
}

///|
fn fatal_mode(mode : ErrorMode) -> Bool {
  mode is (Exit | ExitNoPipe)
}

///|
fn ignores_pipe(mode : ErrorMode) -> Bool {
  mode is (WarnNoPipe | ExitNoPipe)
}

///|
async fn transfer(
  input : &@io.BinaryReader,
  outputs : Array[Sink],
  mode : ErrorMode,
) -> Int32 {
  let chunks = @stream.ChunkReader::new(input)
  let mut failed = false
  while outputs.any(output => output.active) {
    let chunk = chunks.read() catch {
      error => {
        @stdio.stderr.text.write("tee: read error: \{error_text(error)}\n")
        return 1
      }
    }
    guard chunk is Some(chunk) else { break }
    for output in outputs {
      if !output.active {
        continue
      }
      output.writer.write(chunk) catch {
        error => {
          output.active = false
          if pipe_error(error) {
            if mode is Traditional {
              @stdio.stderr.text.write(
                "tee: unsupported capability: SIGPIPE termination\n",
              )
              return 2
            }
            if ignores_pipe(mode) {
              continue
            }
          }
          @stdio.stderr.text.write(
            "tee: \{diagnostic_name(output.name)}: \{error_text(error)}\n",
          )
          failed = true
          if fatal_mode(mode) {
            return 1
          }
        }
      }
    }
  }
  if failed {
    1
  } else {
    0
  }
}

///|
pub async fn run_main() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("tee: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("tee \{MODULE_VERSION}\n")
    return
  }
  if parsed.contains("ignore-interrupts") {
    @signal.set_global_cancellation_signals([SIGTERM, SIGHUP, SIGBREAK])
  }
  let mut mode = Traditional
  for occurrence in parsed.occurrences.get("output-error").unwrap_or([]) {
    let choice = @args.gnu_choice(
      "--output-error",
      occurrence.unwrap_or("warn-nopipe"),
      [["warn"], ["warn-nopipe"], ["exit"], ["exit-nopipe"]],
    ) catch {
      CliError(message~, ..) => {
        @stdio.stderr.text.write(
          "tee: \{message}\nTry 'tee --help' for more information.\n",
        )
        @env.exit(1)
        return
      }
    }
    mode = match choice {
      "warn" => Warn
      "warn-nopipe" => WarnNoPipe
      "exit" => Exit
      _ => ExitNoPipe
    }
  }
  let files : Array[@fs.File] = []
  defer (for file in files {
    file.close()
  })
  let outputs : Array[Sink] = [
    { name: "standard output", writer: @stdio.stdout, active: true, },
  ]
  let mut opening_failed = false
  for path in parsed.operands {
    let file = @fsops.open_output(
      path,
      if parsed.contains("append") {
        AppendOrCreate
      } else {
        CreateOrTruncate
      },
    ) catch {
      error => {
        @stdio.stderr.text.write(
          "tee: \{diagnostic_name(path)}: \{open_error_text(path, error)}\n",
        )
        opening_failed = true
        if fatal_mode(mode) {
          @env.exit(1)
          return
        }
        continue
      }
    }
    files.push(file)
    outputs.push({ name: path, writer: file, active: true, })
  }
  let status = transfer(@stdio.stdin, outputs, mode)
  if status != 0 || opening_failed {
    @env.exit(if status == 2 { 2 } else { 1 })
  }
}
