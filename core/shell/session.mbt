///|
#derive(Eq, Hash)
pub(all) enum OptionFlag {
  Errexit
  Nounset
  Noexec
  Noglob
  Noclobber
  Allexport
  Verbose
  Xtrace
}

///|
pub fn OptionFlag::parse(name : String) -> OptionFlag? {
  match name {
    "e" | "errexit" => Some(Errexit)
    "u" | "nounset" => Some(Nounset)
    "n" | "noexec" => Some(Noexec)
    "f" | "noglob" => Some(Noglob)
    "C" | "noclobber" => Some(Noclobber)
    "a" | "allexport" => Some(Allexport)
    "v" | "verbose" => Some(Verbose)
    "x" | "xtrace" => Some(Xtrace)
    _ => None
  }
}

///|
/// A persistent shell session. Each feed owns exactly the supplied source;
/// the session never reads command source from its command-input reader.
struct Session {
  context : Context
  pending : StringBuilder
  interactive : Bool
  mut finished : Bool
}

///|
#derive(Eq, Debug)
pub(all) enum SessionResult {
  NeedMoreInput
  Completed(Int32)
  Exit(Int32)
}

///|
pub fn Session::new(
  name~ : String = "sh",
  args~ : Array[String] = [],
  env~ : Map[String, String] = @child_process.default_environment(),
  cwd? : String,
  input? : &@io.Reader,
  output? : &@io.Writer,
  error? : &@io.Writer,
  interactive~ : Bool = false,
  options~ : Array[OptionFlag] = [],
) -> Session {
  let cwd = cwd.unwrap_or(@env.current_dir().unwrap_or("."))
  let variables = Map(env.to_array())
  variables["PWD"] = cwd
  let exported = Set(env.keys().collect())
  exported.insert("PWD")
  let context : Context = {
    env: variables,
    exported,
    positional: args.copy(),
    name,
    cwd,
    last_status: 0,
    last_signal: None,
    exited: false,
    exit_status: 0,
    capture: None,
    input,
    output,
    error,
    output_channel: 1,
    error_channel: 2,
    output_buffer_allocated: false,
    functions: Map([]),
    options: Set(options),
    return_status: None,
    loop_control: None,
    loop_depth: 0,
    call_depth: 0,
    substitution_status: None,
    expansion_failed: false,
  }
  { context, pending: StringBuilder(), interactive, finished: false, }
}

///|
/// Signal responsible for the last command status, distinct from an explicit exit.
pub fn Session::last_signal(self : Session) -> Int32? {
  self.context.last_signal
}

///|
pub async fn Session::feed(self : Session, source : String) -> SessionResult {
  if self.finished {
    return Exit(
      if self.context.exited {
        self.context.exit_status
      } else {
        self.context.last_status
      },
    )
  }
  if self.context.exited {
    return Exit(self.context.exit_status)
  }
  self.context.expansion_failed = false
  if self.context.options.contains(Verbose) {
    write_output(self.context, source, error=true)
  }
  self.pending.write_string(source)
  let text = self.pending.to_string()
  if text.has_suffix("\\\n") {
    return NeedMoreInput
  }
  let jobs = parse_input(text) catch {
    IncompleteSyntax(_) => return NeedMoreInput
    InvalidSyntax(message) => {
      self.pending.reset()
      self.context.last_status = 2
      raise ShellError(message)
    }
  }
  self.pending.reset()
  if self.context.options.contains(Noexec) {
    return Completed(0)
  }
  errdefer {
    self.context.last_status = 2
  }
  let status = run_jobs(jobs, self.context)
  if self.context.exited {
    if self.interactive && self.context.expansion_failed {
      self.context.exited = false
    } else {
      return Exit(self.context.exit_status)
    }
  }
  Completed(status)
}

///|
pub async fn Session::finish(self : Session) -> SessionResult {
  if self.finished {
    return Exit(
      if self.context.exited {
        self.context.exit_status
      } else {
        self.context.last_status
      },
    )
  }
  self.finished = true
  if !self.pending.is_empty() {
    let text = self.pending.to_string()
    self.pending.reset()
    let jobs = parse_input(text) catch {
      IncompleteSyntax(message) => {
        self.context.last_status = 2
        raise ShellError("unexpected end of input: " + message)
      }
      InvalidSyntax(message) => {
        self.context.last_status = 2
        raise ShellError(message)
      }
    }
    errdefer {
      self.context.last_status = 2
    }
    if self.context.options.contains(Noexec) {
      return Exit(0)
    }
    let status = run_jobs(jobs, self.context)
    return Exit(
      if self.context.exited {
        self.context.exit_status
      } else {
        status
      },
    )
  }
  Exit(
    if self.context.exited {
      self.context.exit_status
    } else {
      self.context.last_status
    },
  )
}

///|
pub fn Session::prompt(self : Session, continuation~ : Bool = false) -> String {
  self.context.env
  .get(if continuation { "PS2" } else { "PS1" })
  .unwrap_or(if continuation { "> " } else { "$ " })
}

///|
/// Evaluate ENV only for explicitly interactive sessions, without word
/// splitting or pathname expansion. Script execution never loads ENV.
pub async fn Session::load_startup(self : Session) -> Unit {
  if !self.interactive {
    return
  }
  if self.context.env.get("ENV") is Some(value) && value != "" {
    let filename = expand_startup_path(value, self.context)
    if filename != "" {
      let source = @fs.read_file(resolve_path(self.context, filename)).text()
      ignore(run_jobs(parse(source), self.context))
    }
  }
}

///|
/// Read one physical line without prefetching bytes from a foreground child's
/// input. A partial final line is returned before EOF.
pub async fn read_line(input : &@io.Reader) -> String? {
  let bytes : Array[Byte] = []
  let buffer : FixedArray[Byte] = FixedArray::make(1, 0)
  for ;; {
    if input.read(buffer, max_len=1) == 0 {
      return if bytes.is_empty() {
        None
      } else {
        Some(@utf8.decode(Bytes::from_array(bytes)))
      }
    }
    bytes.push(buffer[0])
    if buffer[0] == b'\n' {
      return Some(@utf8.decode(Bytes::from_array(bytes)))
    }
  }
}

///|
/// Run shell source and capture stdout for callers such as make's $(shell).
/// Stderr remains a separate stream and the shell exit status is returned.
pub async fn capture(
  script : String,
  name~ : String = "sh",
  args~ : Array[String] = [],
  env~ : Map[String, String] = @child_process.default_environment(),
  cwd? : String,
) -> (Int32, String) {
  let session = Session::new(name~, args~, env~, cwd?)
  run_substitution(script, session.context)
}

///|
pub extend SessionResult with Eq::{not_equal, equal}

///|
pub extend SessionResult with @debug.Debug::{to_repr}
