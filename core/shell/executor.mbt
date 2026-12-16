///|
fn normalize_status(status : Int32, context : Context) -> Int32 {
  context.last_signal = match @async.platform {
    Windows => None
    _ => if status < 0 { Some(-status) } else { None }
  }
  if status < 0 {
    128 - status
  } else {
    status
  }
}

///|
fn clone_context(context : Context, capture? : CaptureBuffer) -> Context {
  {
    env: Map(context.env.to_array()),
    exported: Set(context.exported.to_array()),
    positional: context.positional.copy(),
    name: context.name,
    cwd: context.cwd,
    last_status: context.last_status,
    last_signal: None,
    exited: false,
    exit_status: 0,
    capture: match capture {
      Some(value) => Some(value)
      None => context.capture
    },
    input: context.input,
    output: context.output,
    error: context.error,
    output_channel: context.output_channel,
    error_channel: context.error_channel,
    output_buffer_allocated: context.output_buffer_allocated,
    functions: Map(context.functions.to_array()),
    options: Set(context.options.to_array()),
    return_status: None,
    loop_control: None,
    loop_depth: 0,
    call_depth: context.call_depth,
    substitution_status: None,
    expansion_failed: false,
  }
}

///|
async fn write_output(
  context : Context,
  value : &@io.Data,
  error~ : Bool = false,
) -> Unit {
  if error {
    error_writer(context).write(value)
  } else {
    if !context.output_buffer_allocated && value.binary().length() > 0 {
      context.output_buffer_allocated = true
    }
    output_writer(context).write(value)
  }
}

///|
async fn builtin_error(context : Context, message : String) -> Int32 {
  write_output(context, "sh: \{message}\n", error=true)
  2
}

///|
async fn copy_child_input(
  reader : &@io.Reader,
  writer : @async_process.WriteToProcess,
) -> Unit {
  let buffer : FixedArray[Byte] = FixedArray::make(8192, 0)
  let bytes = buffer.unsafe_reinterpret_as_bytes()
  while reader.read(buffer) is count && count > 0 {
    writer.write(bytes[:count]) catch {
      // This is the owned pipe's write, not the source read. A child may close
      // stdin before consuming it; its own exit status remains authoritative.
      @binary.WriterError::TransportError(@process_error.OsError(_, ..), ..) =>
        return
      error => raise error
    }
  }
}

///|
async fn copy_child_output(
  reader : @async_process.ReadFromProcess,
  writer : &@io.Writer,
) -> Unit {
  defer reader.close()
  let buffer : FixedArray[Byte] = FixedArray::make(8192, 0)
  let bytes = buffer.unsafe_reinterpret_as_bytes()
  while reader.read_into(buffer.mut_view()) is count && count > 0 {
    writer.write(bytes[:count])
  }
}

///|
async fn launch_external(
  prepared : Prepared,
  context : Context,
  stdin? : @async_process.SharedProcessInput,
  stdout? : @async_process.SharedProcessOutput,
  stderr? : @async_process.SharedProcessOutput,
) -> Int32 {
  @child_process.run(
    @child_process.child(prepared.argv[0], prepared.argv[1:].to_owned(), context={
      cwd: context.cwd,
      env: prepared.env,
    }),
    stdin?=stdin.map(handle => @async_process.ProcessInput::Shared(handle)),
    stdout?=stdout.map(handle => @async_process.ProcessOutput::Shared(handle)),
    stderr?=stderr.map(handle => @async_process.ProcessOutput::Shared(handle)),
  ) catch {
    @process_error.OsError(kind, ..) as error => {
      write_output(context, "sh: \{prepared.argv[0]}: \{error}\n", error=true)
      if kind is (NotFound | NotDirectory) {
        127
      } else {
        126
      }
    }
    error => raise error
  }
}

///|
async fn run_external(prepared : Prepared, context : Context) -> Int32 {
  @async.with_task_group() <| group => {
    let stdin : @async_process.SharedProcessInput? = match context.input {
      None => None
      Some(reader) => {
        let (input, writer) = @async_process.write_to_process()
        group.spawn_bg(
          () => {
            defer writer.close()
            copy_child_input(reader, writer)
          },
          no_wait=true,
        )
        Some(input)
      }
    }
    defer (if stdin is Some(handle) { handle.close() })
    if context.output_channel == context.error_channel {
      let (reader, output) = @async_process.read_from_process()
      defer output.close()
      let writer = output_writer(context)
      group.spawn_bg(() => copy_child_output(reader, writer))
      return normalize_status(
        launch_external(prepared, context, stdin?, stdout=output, stderr=output),
        context,
      )
    }
    let stdout : @async_process.SharedProcessOutput? = if context.output
      is Some(_) ||
      context.capture is Some(_) {
      let (reader, output) = @async_process.read_from_process()
      let writer = output_writer(context)
      group.spawn_bg(() => copy_child_output(reader, writer))
      Some(output)
    } else {
      None
    }
    defer (if stdout is Some(handle) { handle.close() })
    let stderr : @async_process.SharedProcessOutput? = if context.error
      is Some(writer) {
      let (reader, output) = @async_process.read_from_process()
      group.spawn_bg(() => copy_child_output(reader, writer))
      Some(output)
    } else {
      None
    }
    defer (if stderr is Some(handle) { handle.close() })
    normalize_status(
      launch_external(prepared, context, stdin?, stdout?, stderr?),
      context,
    )
  }
}

///|
fn glob_match(pattern : String, value : String) -> Bool {
  let p = pattern.iter().collect()
  let v = value.iter().collect()
  fn go(p : Array[Char], i : Int32, v : Array[Char], j : Int32) -> Bool {
    if i == p.length() {
      return j == v.length()
    }
    if p[i] == '*' {
      return go(p, i + 1, v, j) || (j < v.length() && go(p, i, v, j + 1))
    }
    if p[i] == '\\' && i + 1 < p.length() {
      return j < v.length() && p[i + 1] == v[j] && go(p, i + 2, v, j + 1)
    }
    if p[i] == '[' && j < v.length() {
      let mut end = i + 1
      let negate = p.get(end) == Some('!') || p.get(end) == Some('^')
      if negate {
        end += 1
      }
      let mut matched = false
      let start = end
      while end < p.length() && (p[end] != ']' || end == start) {
        if end + 2 < p.length() && p[end + 1] == '-' && p[end + 2] != ']' {
          if v[j] >= p[end] && v[j] <= p[end + 2] {
            matched = true
          }
          end += 3
        } else {
          if p[end] == v[j] {
            matched = true
          }
          end += 1
        }
      }
      if end < p.length() {
        return matched != negate && go(p, end + 1, v, j + 1)
      }
    }
    j < v.length() && (p[i] == '?' || p[i] == v[j]) && go(p, i + 1, v, j + 1)
  }
  go(p, 0, v, 0)
}

///|
async fn run_jobs(
  jobs : Array[Job],
  context : Context,
  ignore_errexit~ : Bool = false,
) -> Int32 {
  let mut status = context.last_status
  for index, job in jobs {
    if context.exited ||
      context.return_status is Some(_) ||
      context.loop_control is Some(_) {
      break
    }
    let should_run = match job.connector {
      Always => true
      OnSuccess => status == 0
      OnFailure => status != 0
    }
    if should_run {
      status = eval_statement(job.statement, context)
      context.last_status = status
      let tested = jobs.get(index + 1)
        is Some({ connector: OnSuccess | OnFailure, .. })
      if context.options.contains(Errexit) &&
        !ignore_errexit &&
        !tested &&
        status != 0 {
        context.exited = true
        context.exit_status = status
        break
      }
    }
  }
  status
}

///|
async fn eval_statement(statement : Statement, context : Context) -> Int32 {
  match statement {
    Pipeline(pipeline) => run_pipeline(pipeline, context)
    IfStatement(condition, then_body, else_body) => {
      let condition_status = run_jobs(condition, context, ignore_errexit=true)
      if condition_status == 0 {
        run_jobs(then_body, context)
      } else if else_body.is_empty() {
        0
      } else {
        run_jobs(else_body, context)
      }
    }
    CaseStatement(subject, arms) => {
      let value = expand_word(subject, context, split=false, pathname=false).join(
        "",
      )
      for arm in arms {
        for pattern in arm.patterns {
          let patterns = expand_word(
            pattern,
            context,
            split=false,
            pathname=false,
            preserve_pattern=true,
          )
          for pattern in patterns {
            if glob_match(pattern, value) {
              return run_jobs(arm.body, context)
            }
          }
        }
      }
      0
    }
    ForStatement(name, words, body) => {
      let values : Array[String] = []
      for word in words {
        values.append(expand_word(word, context))
      }
      let mut status = 0
      context.loop_depth += 1
      defer {
        context.loop_depth -= 1
      }
      for value in values {
        context.env[name] = value
        status = run_jobs(body, context)
        if context.take_loop_break() {
          break
        }
        if context.exited || context.return_status is Some(_) {
          break
        }
      }
      status
    }
    LoopStatement(condition, body, until) => {
      let mut status = 0
      context.loop_depth += 1
      defer {
        context.loop_depth -= 1
      }
      for ;; {
        let condition_status = run_jobs(condition, context, ignore_errexit=true)
        if context.loop_control is Some(_) {
          if context.take_loop_break() {
            break
          }
          continue
        }
        if context.exited ||
          context.return_status is Some(_) ||
          (condition_status == 0) == until {
          break
        }
        status = run_jobs(body, context)
        if context.take_loop_break() {
          break
        }
        if context.exited || context.return_status is Some(_) {
          break
        }
      }
      status
    }
    FunctionStatement(name, body) => {
      context.functions[name] = body
      0
    }
    GroupStatement(body, subshell) =>
      if subshell {
        let child = clone_context(context)
        let status = run_jobs(body, child)
        context.last_signal = child.last_signal
        status
      } else {
        run_jobs(body, context)
      }
  }
}

///|
async fn run_substitution(script : String, parent : Context) -> (Int32, String) {
  let buffer : CaptureBuffer = { bytes: [], }
  let nested = clone_context(parent, capture=buffer)
  nested.output = None
  nested.output_channel = nested.output_channel.max(nested.error_channel) + 1
  let status = run_jobs(parse(script), nested) catch {
    ShellError(message) => raise ShellError("command substitution: \{message}")
    err => raise err
  }
  (if nested.exited { nested.exit_status } else { status }, buffer.text())
}

///|
fn special_builtin(name : String) -> Bool {
  [
    ":", "export", "unset", "set", "shift", "return", "break", "continue", "exit",
    ".",
  ].contains(name)
}

///|
async fn execute_prepared(prepared : Prepared, context : Context) -> Int32 {
  if context.options.contains(Xtrace) {
    let words = [ for key, value in prepared.assignments => key + "=" + value ]
    words.append(prepared.argv)
    write_output(
      context,
      context.env.get("PS4").unwrap_or("+ ") + words.join(" ") + "\n",
      error=true,
    )
  }
  if context.options.contains(Allexport) &&
    (prepared.argv.is_empty() || special_builtin(prepared.argv[0])) {
    for key in prepared.assignments.keys() {
      context.exported.insert(key)
    }
  }
  if prepared.argv.is_empty() {
    context.env.merge_in_place(prepared.assignments)
    return context.substitution_status.unwrap_or(0)
  }
  let previous : Map[String, String?] = Map([])
  let previous_exported = Set(context.exported.to_array())
  for name, value in prepared.assignments {
    previous[name] = context.env.get(name)
    context.env[name] = value
  }
  let special = special_builtin(prepared.argv[0])
  if !special {
    for name in prepared.assignments.keys() {
      context.exported.insert(name)
    }
  }
  defer (if !special {
    for name, value in previous {
      match value {
        Some(value) => context.env[name] = value
        None => context.env.remove(name)
      }
    }
    for name in prepared.assignments.keys() {
      if !previous_exported.contains(name) {
        context.exported.remove(name)
      }
    }
  })
  match run_builtin(prepared.argv, context) {
    Some(status) => status
    None =>
      match context.functions.get(prepared.argv[0]) {
        Some(body) => {
          let previous_args = context.positional
          let previous_return = context.return_status
          context.return_status = None
          context.positional = prepared.argv[1:].to_owned()
          context.call_depth += 1
          defer {
            context.positional = previous_args
            context.return_status = previous_return
            context.call_depth -= 1
          }
          let status = run_jobs(body, context)
          context.return_status.unwrap_or(status)
        }
        None => run_external(prepared, context)
      }
  }
}

///|
async fn run_command(command : Command, context : Context) -> Int32 {
  context.last_signal = None
  let (argv, assignment_words) = prepare_words(command, context) catch {
    ShellError(message) => {
      context.exited = true
      context.expansion_failed = true
      context.exit_status = 2
      return builtin_error(context, message)
    }
    error => raise error
  }
  let redirects = prepare_redirects(command.redirects, context) catch {
    ShellError(message) => {
      context.exited = true
      context.expansion_failed = true
      context.exit_status = 2
      return builtin_error(context, message)
    }
    error => raise error
  }
  let previous_input = context.input
  let previous_output = context.output
  let previous_error = context.error
  let previous_output_channel = context.output_channel
  let previous_error_channel = context.error_channel
  let files : Array[@fs.File] = []
  let memories : Array[@io.MemoryReader] = []
  let mut redirected = false
  defer {
    for file in files {
      file.close()
    }
    for reader in memories {
      reader.close()
    }
    context.input = previous_input
    context.output = previous_output
    context.error = previous_error
    context.output_channel = previous_output_channel
    context.error_channel = previous_error_channel
  }
  try {
    for redirect in redirects {
      match redirect {
        ReadPath(path) => {
          let file = @fs.open(path, mode=ReadOnly) catch {
            @os_error.OSError(_) as error => raise ShellError(error.to_string())
            error => raise error
          }
          files.push(file)
          context.input = Some(file)
        }
        HereBody(body, expand) => {
          let data = if expand {
            expand_startup_path(body, context, escape_quote=false)
          } else {
            body
          }
          let reader = @io.MemoryReader(writer => writer.write(data))
          memories.push(reader)
          context.input = Some(reader)
        }
        WritePath(path, append, error) => {
          let file = @fs.open(
            path,
            mode=WriteOnly,
            create_mode=if append {
              OpenOrCreate
            } else if context.options.contains(Noclobber) {
              CreateNew
            } else {
              CreateOrTruncate
            },
            append~,
          ) catch {
            @os_error.OSError(_) as error => raise ShellError(error.to_string())
            error => raise error
          }
          files.push(file)
          let channel = context.output_channel.max(context.error_channel) + 1
          if error {
            context.error = Some(file)
            context.error_channel = channel
          } else {
            context.output = Some(file)
            context.output_channel = channel
          }
        }
        CopyTarget(destination, value) => {
          if value == "-" {
            raise ShellError(
              "closing descriptors requires a public child descriptor API",
            )
          }
          let source = @string.parse_int(value) catch { _ => -1 }
          if destination == 0 && source == 0 {
            continue
          }
          if !(destination == 1 || destination == 2) ||
            !(source == 1 || source == 2) {
            raise ShellError(
              "descriptor redirection supports stdout/stderr copies and stdin self-copies; other descriptors require a public child descriptor API",
            )
          }
          let writer = if source == 1 {
            output_writer(context)
          } else {
            error_writer(context)
          }
          let channel = if source == 1 {
            context.output_channel
          } else {
            context.error_channel
          }
          if destination == 1 {
            context.output = Some(writer)
            context.output_channel = channel
          } else {
            context.error = Some(writer)
            context.error_channel = channel
          }
        }
      }
    }
    redirected = true
    let prepared = prepare_assignments(argv, assignment_words, context) catch {
      ShellError(message) => {
        context.exited = true
        context.expansion_failed = true
        context.exit_status = 2
        return builtin_error(context, message)
      }
      error => raise error
    }
    execute_prepared(prepared, context)
  } catch {
    ShellError(message) => {
      if !redirected && special_builtin(argv.get(0).unwrap_or("")) {
        context.exited = true
        context.expansion_failed = true
        context.exit_status = 2
      }
      builtin_error(context, message)
    }
    @io.PipeClosed => {
      context.last_signal = match @async.platform {
        Windows => None
        _ => Some(13)
      }
      141
    }
    err => raise err
  }
}

///|
async fn run_pipeline(pipeline : Pipeline, context : Context) -> Int32 {
  if pipeline.commands.length() == 1 {
    return run_command(pipeline.commands[0], context)
  }
  @async.with_task_group() <| group => {
    let pipes : Array[(@io.PipeRead, @io.PipeWrite)] = []
    for _ in 1..<pipeline.commands.length() {
      pipes.push(@io.pipe())
    }
    let tasks : Array[@async.Task[(Int32, Int32?)]] = []
    for index, command in pipeline.commands {
      let child = clone_context(context)
      if index > 0 {
        child.input = Some(pipes[index - 1].0)
      }
      if index + 1 < pipeline.commands.length() {
        child.output = Some(pipes[index].1)
        child.output_channel = child.output_channel.max(child.error_channel) + 1
      }
      tasks.push(
        group.spawn(() => {
          defer {
            if index > 0 {
              pipes[index - 1].0.close()
            }
            if index + 1 < pipeline.commands.length() {
              pipes[index].1.close()
            }
          }
          let status = run_command(command, child)
          (status, child.last_signal)
        }),
      )
    }
    let mut status = 0
    for task in tasks {
      let (result, signal) = task.wait()
      status = result
      context.last_signal = signal
    }
    status
  }
}
