///|
async fn run_find_child(
  argv : Array[String],
  cwd? : String,
  trace~ : Bool,
  confirmed~ : Bool = false,
) -> Bool {
  guard argv.get(0) is Some(program) else { abort("empty find child argv") }
  let context : @process.ExecutionContext = match cwd {
    Some(cwd) => { cwd, env: @process.default_environment(), }
    None => @process.ExecutionContext::current()
  }
  if trace {
    let words = argv.map(@quoting.locale_word).join(" ")
    @stdio.stderr.text.write(
      "DebugExec: launching process (argc=\{argv.length()}): \{words}\n",
    )
  }
  let mut code = 0
  @async.with_task_group(group => {
    let child = @child_process.spawn(
      group,
      program,
      argv[1:],
      extra_env=context.env,
      inherit_env=false,
      cwd=context.cwd,
      stdin=if confirmed { Empty } else { Inherit },
      no_console_window=true,
      cancel_handler=@child_process.hard_cancel(),
    )
    code = child.wait()
    if trace && code >= 0 {
      @stdio.stderr.text.write(
        "DebugExec: process (PID=\{child.pid}) terminated with exit status: \{code}\n",
      )
    }
  }) catch {
    @os_error.OsError(_, ..) as error => {
      @stdio.stderr.text.write(
        "find: \{@quoting.locale_word(program)}: \{find_error_message(error)}\n",
      )
      return false
    }
    error => raise error
  }
  if code < 0 {
    @stdio.stderr.text.write(
      "find: \{@quoting.locale_word(program)} terminated by signal \{-code}\n",
    )
  }
  code == 0
}

///|
priv suberror QuitWalk

///|
async fn Action::execute(
  self : Action,
  entry : Entry,
  context : FindEvaluation,
) -> Bool {
  match self {
    Write(target, style) =>
      match target {
        Stdout => context.write_entry(style, entry, @stdio.stdout, None)
        Stderr => context.write_entry(style, entry, @stdio.stderr, None)
        File(index) => {
          let file = context.outputs.files[index]
          if file.failed {
            return true
          }
          context.write_entry(style, entry, file.writer, Some(file.writer)) catch {
            SkipEntry => raise SkipEntry
            error => {
              file.report(error)
              true
            }
          }
        }
      }
    Quit => raise QuitWalk
    Exec(command, mode, in_dir~) => {
      if mode is Confirm {
        @stdio.stderr.text.write("< \{command[0]} ... \{entry.path} > ? ")
        guard @stdio.stdin.read_until(b"\n") is Some(reply) &&
          !reply.is_empty() &&
          reply[0] is (b'y' | b'Y') else {
          return false
        }
      }
      let (target, cwd) = if in_dir {
        let name = base_name(entry.path, keep_separator=true)
        (
          if name == "/" {
            name
          } else {
            "./" + name
          },
          Some(@path.Path(entry.path).dirname().to_string()),
        )
      } else {
        (entry.path, None)
      }
      if mode is Batch(id) {
        if !context.batches[id].push(target, cwd?) {
          entry.failed = true
        }
        true
      } else {
        let argv = command.map(argument => {
          argument.replace_all(old="{}", new=target)
        })
        run_find_child(
          argv,
          cwd?,
          confirmed=mode is Confirm,
          trace=context.debug.exec,
        )
      }
    }
    Delete => {
      // GNU protects the literal starting point ".". Other dot spellings are
      // passed to the filesystem and retain their actual deletion errors.
      if entry.path == "." {
        return true
      }
      try {
        if entry.kind == Some(Directory) {
          @dir.remove(entry.path)
          if entry.directory is Some(directory) {
            directory.state = Unread
          }
        } else {
          @fs.remove(entry.path) catch {
            @os_error.OsError(_, raw_code=21, ..) if !(@async.platform
              is Windows) => @dir.remove(entry.path)
            err => raise err
          }
        }
        true
      } catch {
        @os_error.OsError(NotFound, ..) if entry.ignore_race => true
        @os_error.OsError(_, ..) as error => {
          entry.failed = true
          @stdio.stderr.text.write(
            "find: cannot delete \{@quoting.locale_word(entry.path)}: \{find_os_message(error)}\n",
          )
          false
        }
        error => raise error
      }
    }
  }
}

///|
async fn FindEvaluation::write_entry(
  self : FindEvaluation,
  style : @expression.PrintStyle,
  entry : Entry,
  out : &@io.BinaryWriter,
  buffered : @stream.BlockWriter?,
) -> Bool {
  match style {
    Path(zero~) => {
      out.write(@utf8.encode(entry.path + (if zero { "\u0000" } else { "\n" })))
      true
    }
    Formatted(parts) => entry.print_format(parts, out, buffered, self)
  }
}
