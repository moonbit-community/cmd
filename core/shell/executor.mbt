///|
fn clone_context(context : Context) -> Context {
  {
    ..context,
    env: context.env.copy(),
    exported: context.exported.copy(),
    positional: context.positional.copy(),
    functions: context.functions.copy(),
    options: context.options.copy(),
    last_signal: None,
    flow: Running,
    loop_depth: 0,
    substitution_status: None,
  }
}

///|
async fn write_output(
  context : Context,
  value : String,
  error~ : Bool = false,
) -> Unit {
  if error {
    error_writer(context).write(@utf8.encode(value))
  } else {
    if !context.output_buffer_allocated && !value.is_empty() {
      context.output_buffer_allocated = true
    }
    output_writer(context).write(@utf8.encode(value))
  }
}

///|
async fn builtin_error(context : Context, message : String) -> Int32 {
  write_output(context, "sh: \{message}\n", error=true)
  2
}

///|
async fn run_jobs(
  jobs : Array[Job],
  context : Context,
  condition~ : Bool = false,
) -> Int32 {
  let inherited = context.tested
  defer {
    context.tested = inherited
  }
  for index, job in jobs {
    guard context.flow is Running else { break }
    match job.connector {
      OnSuccess if context.last_status != 0 => continue
      OnFailure if context.last_status == 0 => continue
      _ => ()
    }
    // Conditions and non-final AND/OR operands also test nested commands.
    // A compound list must not reapply -e to an exempt final status.
    context.tested = inherited ||
      condition ||
      jobs.get(index + 1) is Some({ connector: OnSuccess | OnFailure, .. })
    context.last_signal = None
    context.last_status = eval_statement(job.statement, context)
    if context.flow is Running &&
      context.last_status != 0 &&
      !context.tested &&
      context.options.contains(Errexit) &&
      job.statement is (Pipeline(_) | GroupStatement(_, true)) {
      context.flow = ExitShell
    }
  }
  context.last_status
}

///|
async fn run_call(
  body : Array[Job],
  context : Context,
  args? : Array[String],
) -> Int32 {
  let previous = context.positional
  if args is Some(values) {
    context.positional = values
  }
  context.call_depth += 1
  defer {
    context.positional = previous
    context.call_depth -= 1
    if context.flow is ReturnFromCall {
      context.flow = Running
    }
  }
  run_jobs(body, context)
}

///|
async fn eval_statement(statement : Statement, context : Context) -> Int32 {
  match statement {
    Pipeline(pipeline) => run_pipeline(pipeline, context)
    IfStatement(condition, then_body, else_body) => {
      let condition_status = run_jobs(condition, context, condition=true)
      guard context.flow is Running else { return condition_status }
      if condition_status == 0 {
        run_jobs(then_body, context)
      } else if else_body.is_empty() {
        context.last_signal = None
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
            if ShellPattern::compile(pattern).matches(value) {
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
        if context.leave_loop() {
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
        let condition_status = run_jobs(condition, context, condition=true)
        if !(context.flow is Running) {
          if context.leave_loop() {
            return condition_status
          }
          continue
        }
        if (condition_status == 0) == until {
          context.last_signal = None
          break
        }
        status = run_jobs(body, context)
        if context.leave_loop() {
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
  let buffer = CaptureBuffer::new()
  let nested = clone_context(parent)
  nested.outputs = Separate(Some(buffer), parent.outputs.stderr())
  let status = run_jobs(parse(script), nested) catch {
    ShellError(message) => raise ShellError("command substitution: \{message}")
    err => raise err
  }
  (status, buffer.text())
}

///|
fn special_builtin(name : String) -> Bool {
  name
  is (":"
  | "export"
  | "unset"
  | "set"
  | "shift"
  | "return"
  | "break"
  | "continue"
  | "exit"
  | ".")
}

///|
async fn execute_command(
  argv : Array[String],
  prefixes : ArrayView[Word],
  context : Context,
) -> Int32 {
  let temporary = !argv.is_empty() && !special_builtin(argv[0])
  let previous : Map[String, (String?, Bool)] = Map([])
  defer (for name, saved in previous {
    let (value, exported) = saved
    match value {
      Some(value) => context.env[name] = value
      None => context.env.remove(name)
    }
    if exported {
      context.exported.insert(name)
    } else {
      context.exported.remove(name)
    }
  })
  let trace = if context.options.contains(Xtrace) { Some([]) } else { None }
  for prefix in prefixes {
    let word = expand_word(prefix, context, split=false, pathname=false) catch {
      ShellError(message) => {
        context.flow = ExpansionFailure
        return builtin_error(context, message)
      }
      error => raise error
    }
    let value = word.join("")
    // prepare_words has already recognized the literal NAME= prefix.
    let (key, assigned) = value.split_once("=").unwrap()
    let name = key.to_owned()
    // Expansion may itself assign variables. Save only the first binding
    // shadowed by a temporary prefix, after evaluating its right-hand side.
    if temporary && !previous.contains(name) {
      previous[name] = (context.env.get(name), context.exported.contains(name))
    }
    context.env[name] = assigned.to_owned()
    if temporary || context.options.contains(Allexport) {
      context.exported.insert(name)
    }
    if trace is Some(words) {
      words.push(value)
    }
  }
  if trace is Some(words) {
    words.append(argv)
    write_output(
      context,
      context.env.get("PS4").unwrap_or("+ ") + words.join(" ") + "\n",
      error=true,
    )
  }
  guard !argv.is_empty() else {
    return context.substitution_status.unwrap_or(0)
  }
  try {
    if run_builtin(argv, context) is Some(status) {
      return status
    }
    if context.functions.get(argv[0]) is Some(body) {
      return run_call(body, context, args=argv[1:].to_owned())
    }
    run_external(argv, context)
  } catch {
    ShellError(message) => builtin_error(context, message)
    err => raise err
  }
}

///|
async fn run_redirected(
  argv : Array[String],
  prefixes : ArrayView[Word],
  redirects : Array[ExpandedRedirect],
  context : Context,
) -> Int32 {
  let previous_input = context.input
  let previous_outputs = context.outputs
  let files : Array[@fs.File] = []
  let memories : Array[@io.MemoryReader] = []
  defer {
    for file in files {
      file.close()
    }
    for reader in memories {
      reader.close()
    }
    context.input = previous_input
    context.outputs = previous_outputs
  }
  try {
    for redirect in redirects {
      match redirect {
        ReadPath(path) => {
          let file = @fs.open(path, mode=ReadOnly) catch {
            @os_error.OsError(_, ..) as error =>
              raise ShellError(error.to_string())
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
          let reader = @io.MemoryReader(writer => {
            writer.write(@utf8.encode(data))
          })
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
            @os_error.OsError(_, ..) as error =>
              raise ShellError(error.to_string())
            error => raise error
          }
          files.push(file)
          context.outputs = if error {
            Separate(context.outputs.stdout(), Some(file))
          } else {
            Separate(Some(file), context.outputs.stderr())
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
          if source != destination {
            context.outputs = Merged(
              if source == 1 {
                output_writer(context)
              } else {
                error_writer(context)
              },
            )
          }
        }
      }
    }
  } catch {
    ShellError(message) => {
      if !argv.is_empty() && special_builtin(argv[0]) {
        context.flow = ExpansionFailure
      }
      return builtin_error(context, message)
    }
    err => raise err
  }
  execute_command(argv, prefixes, context)
}

///|
async fn run_command(command : Command, context : Context) -> Int32 {
  let (argv, prefixes, redirects) = try {
    let (argv, prefixes) = prepare_words(command, context)
    (argv, prefixes, prepare_redirects(command.redirects, context))
  } catch {
    ShellError(message) => {
      context.flow = ExpansionFailure
      return builtin_error(context, message)
    }
    error => raise error
  }
  try {
    if redirects.is_empty() {
      execute_command(argv, prefixes, context)
    } else {
      run_redirected(argv, prefixes, redirects, context)
    }
  } catch {
    @io.WriterError::TransportError(@io.PipeClosed, ..) =>
      normalize_status(-13, context)
    err => raise err
  }
}

///|
async fn run_pipeline(pipeline : Pipeline, context : Context) -> Int32 {
  if pipeline.commands.length() == 1 {
    return run_command(pipeline.commands[0], context)
  }
  let mut result = 0
  @async.with_task_group() <| group => {
    let mut previous : @io.MemoryPipeRead? = None
    let last = pipeline.commands.length() - 1
    for index in 0..<last {
      let child = clone_context(context)
      let input = previous
      if input is Some(reader) {
        child.input = Some(reader)
      }
      let (reader, writer) = @io.memory_pipe()
      previous = Some(reader)
      child.outputs = Separate(Some(writer), child.outputs.stderr())
      let command = pipeline.commands[index]
      group.spawn_bg(() => {
        defer {
          writer.close()
          if input is Some(reader) {
            reader.close()
          }
        }
        ignore(run_command(command, child))
      })
    }
    let child = clone_context(context)
    let input = previous.unwrap()
    defer input.close()
    child.input = Some(input)
    result = run_command(pipeline.commands[last], child)
    context.last_signal = child.last_signal
  }
  result
}
