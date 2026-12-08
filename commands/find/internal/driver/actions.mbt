///|
async fn run_find_child(argv : Array[String]) -> Int32 {
  guard argv.get(0) is Some(program) else { abort("empty find child argv") }
  let spec = @process.child(program, argv[1:].to_owned())
  @async.with_task_group() <| group => {
    let child = @child_process.spawn(
      group,
      spec.program,
      spec.args,
      extra_env=spec.context.env,
      inherit_env=false,
      cwd=spec.context.cwd,
      no_console_window=true,
      cancel_handler=@child_process.hard_cancel(),
    ) catch {
      @os_error.OSError(_) as error => {
        @stdio.stderr.write(
          "find: \{@quoting.locale_word(program)}: \{find_os_message(error)}\n",
        )
        return 1
      }
      error => raise error
    }
    child.wait()
  }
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
        Stdout => style.write_entry(entry, @stdio.stdout, None)
        Stderr => style.write_entry(entry, @stdio.stderr, None)
        File(index) => {
          let file = context.outputs.files[index]
          if file.failed {
            return true
          }
          style.write_entry(entry, file.writer, Some(file.writer)) catch {
            error => {
              file.report(error)
              true
            }
          }
        }
      }
    Quit => raise QuitWalk
    Exec(command, grouped) =>
      if grouped is Some(id) {
        if !context.batches[id].push(entry.path) {
          entry.failed = true
        }
        true
      } else {
        let argv = command.map(argument => {
          argument.replace_all(old="{}", new=entry.path)
        })
        let code = run_find_child(argv)
        if code < 0 {
          @stdio.stderr.write(
            "find: '\{command[0]}' terminated by signal \{-code}\n",
          )
        }
        code == 0
      }
    Delete => {
      // GNU protects the literal starting point ".". Other dot spellings are
      // passed to the filesystem and retain their actual deletion errors.
      if entry.path == "." {
        return true
      }
      try {
        if entry.kind == Some(Directory) {
          @fs.rmdir(entry.path)
          if entry.directory is Some(directory) {
            directory.state = Unread
          }
        } else {
          @fs.remove(entry.path) catch {
            @os_error.OSError(21, ..) if !(@async.platform is Windows) =>
              @fs.rmdir(entry.path)
            err => raise err
          }
        }
        true
      } catch {
        @os_error.OSError(_) as error if entry.ignore_race && error.is_ENOENT() =>
          true
        @os_error.OSError(_) as error => {
          entry.failed = true
          @stdio.stderr.write(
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
async fn @expression.PrintStyle::write_entry(
  self : @expression.PrintStyle,
  entry : Entry,
  out : &@io.Writer,
  buffered : @stream.BlockWriter?,
) -> Bool {
  match self {
    Path(zero~) => {
      out.write(entry.path + (if zero { "\u0000" } else { "\n" }))
      true
    }
    Formatted(parts) => entry.print_format(parts, out, buffered)
  }
}
