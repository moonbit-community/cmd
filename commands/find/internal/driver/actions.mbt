///|
async fn run_find_child(
  argv : Array[String],
  confirmed~ : Bool = false,
) -> Int32 {
  guard argv.get(0) is Some(program) else { abort("empty find child argv") }
  let spec = @process.child(program, argv[1:].to_owned())
  @process.run(spec, stdin=if confirmed { Empty } else { Inherit }) catch {
    @file_error.OsError(_, ..) as error => {
      @stdio.stderr.write(
        "find: \{@quoting.locale_word(program)}: \{find_error_message(error)}\n",
      )
      1
    }
    error => raise error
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
        Stdout => context.write_entry(style, entry, @stdio.stdout, None)
        Stderr => context.write_entry(style, entry, @stdio.stderr, None)
        File(index) => {
          let file = context.outputs.files[index]
          if file.failed {
            return true
          }
          context.write_entry(style, entry, file.writer, Some(file.writer)) catch {
            error => {
              file.report(error)
              true
            }
          }
        }
      }
    Quit => raise QuitWalk
    Exec(command, mode) =>
      if mode is Batch(id) {
        if !context.batches[id].push(entry.path) {
          entry.failed = true
        }
        true
      } else {
        if mode is Confirm {
          @stdio.stderr.write("< \{command[0]} ... \{entry.path} > ? ")
          guard @binary_stdio.stdin.read_until(b"\n") is Some(reply) &&
            !reply.is_empty() &&
            reply[0] is (b'y' | b'Y') else {
            return false
          }
        }
        let argv = command.map(argument => {
          argument.replace_all(old="{}", new=entry.path)
        })
        let code = run_find_child(argv, confirmed=mode is Confirm)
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
async fn FindEvaluation::write_entry(
  self : FindEvaluation,
  style : @expression.PrintStyle,
  entry : Entry,
  out : &@io.Writer,
  buffered : @stream.BlockWriter?,
) -> Bool {
  match style {
    Path(zero~) => {
      out.write(entry.path + (if zero { "\u0000" } else { "\n" }))
      true
    }
    Formatted(parts) => entry.print_format(parts, out, buffered, self)
  }
}
