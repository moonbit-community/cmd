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
  mut pending : String
  interactive : Bool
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
  input? : &@io.BinaryReader,
  output? : &@io.BinaryWriter,
  error? : &@io.BinaryWriter,
  interactive~ : Bool = false,
  options~ : Array[OptionFlag] = [],
) -> Session {
  let cwd = cwd.unwrap_or(@env.current_dir().unwrap_or("."))
  let variables = env.copy()
  variables["PWD"] = cwd
  let exported = Set::from_iter(env.keys())
  exported.insert("PWD")
  let context : Context = {
    env: variables,
    exported,
    positional: args.copy(),
    name,
    cwd,
    last_status: 0,
    last_signal: None,
    flow: Running,
    tested: false,
    input,
    outputs: Separate(output, error),
    output_buffer_allocated: false,
    functions: Map([]),
    options: Set(options),
    loop_depth: 0,
    call_depth: 0,
    substitution_status: None,
  }
  { context, pending: "", interactive, }
}

///|
/// Signal responsible for the last command status, distinct from an explicit exit.
pub fn Session::last_signal(self : Session) -> Int32? {
  self.context.last_signal
}

///|
async fn Session::evaluate(
  self : Session,
  source : String,
  eof~ : Bool,
) -> Unit {
  let context = self.context
  guard context.flow is Running else { return }
  if source.is_empty() && self.pending.is_empty() {
    return
  }
  errdefer {
    context.last_status = 2
    context.last_signal = None
  }
  if context.options.contains(Verbose) && !source.is_empty() {
    write_output(context, source, error=true)
  }
  let text = if self.pending.is_empty() {
    source
  } else {
    self.pending + source
  }
  self.pending = ""
  let jobs = parse_input(text, eof~) catch {
    IncompleteSyntax(_) if !eof => {
      self.pending = text
      return
    }
    IncompleteSyntax(message) =>
      raise ShellError("unexpected end of input: " + message)
    InvalidSyntax(message) => raise ShellError(message)
  }
  if context.options.contains(Noexec) {
    context.last_status = 0
    context.last_signal = None
  } else {
    ignore(run_jobs(jobs, context))
  }
}

///|
pub async fn Session::feed(self : Session, source : String) -> SessionResult {
  self.evaluate(source, eof=false)
  if !self.pending.is_empty() {
    return NeedMoreInput
  }
  let context = self.context
  if self.interactive && context.flow is ExpansionFailure {
    context.flow = Running
  }
  if context.flow is Running {
    Completed(context.last_status)
  } else {
    Exit(context.last_status)
  }
}

///|
/// Evaluate the remaining script through EOF and return its final status.
/// Use feed instead when more source may follow.
pub async fn Session::run(self : Session, source : String) -> Int32 {
  defer {
    self.context.flow = ExitShell
  }
  self.evaluate(source, eof=true)
  self.context.last_status
}

///|
pub async fn Session::finish(self : Session) -> SessionResult {
  Exit(self.run(""))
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
      let source = @fs.read_text(resolve_path(self.context, filename))
      ignore(run_jobs(parse(source), self.context))
    }
  }
}

///|
/// Read one physical line without prefetching bytes from a foreground child's
/// input. A partial final line is returned before EOF.
pub async fn read_line(input : &@io.BinaryReader) -> String? {
  let bytes = @buffer.Buffer()
  let buffer : FixedArray[Byte] = FixedArray::make(1, 0)
  for ;; {
    if input.read_into(buffer.mut_view()) == 0 {
      return if bytes.is_empty() {
        None
      } else {
        Some(@utf8.decode(bytes.to_bytes()))
      }
    }
    bytes.write_byte(buffer[0])
    if buffer[0] == b'\n' {
      return Some(@utf8.decode(bytes.to_bytes()))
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
