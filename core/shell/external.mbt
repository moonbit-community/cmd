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
async fn copy_child_input(
  reader : &@io.BinaryReader,
  writer : @async_process.WriteToProcess,
) -> Unit {
  let buffer : FixedArray[Byte] = FixedArray::make(8192, 0)
  let bytes = buffer.unsafe_reinterpret_as_bytes()
  while reader.read_into(buffer.mut_view()) is count && count > 0 {
    writer.write(bytes[:count]) catch {
      // This is the owned pipe's write, not the source read. A child may close
      // stdin before consuming it; its own exit status remains authoritative.
      @io.WriterError::TransportError(@os_error.OsError(_, ..), ..) => return
      error => raise error
    }
  }
}

///|
async fn copy_child_output(
  reader : @async_process.ReadFromProcess,
  writer : &@io.BinaryWriter,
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
  argv : Array[String],
  context : Context,
  stdin? : @async_process.SharedProcessInput,
  stdout? : @async_process.SharedProcessOutput,
  stderr? : @async_process.SharedProcessOutput,
) -> Int32 {
  let env = Map([])
  for name in context.exported {
    if context.env.get(name) is Some(value) {
      env[name] = value
    }
  }
  @child_process.run(
    @child_process.child(argv[0], argv[1:].to_owned(), context={
      cwd: context.cwd,
      env,
    }),
    stdin?=stdin.map(handle => @async_process.ProcessInput::Shared(handle)),
    stdout?=stdout.map(handle => @async_process.ProcessOutput::Shared(handle)),
    stderr?=stderr.map(handle => @async_process.ProcessOutput::Shared(handle)),
  ) catch {
    @os_error.OsError(kind, ..) as error => {
      write_output(context, "sh: \{argv[0]}: \{error}\n", error=true)
      @child_process.launch_failure_status(
        if kind is (NotFound | NotDirectory) {
          CommandNotFound
        } else {
          CommandNotInvokable
        },
      )
    }
    error => raise error
  }
}

///|
async fn run_external(argv : Array[String], context : Context) -> Int32 {
  let mut status = 0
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
    fn pipe_to(
      writer : &@io.BinaryWriter,
    ) -> @async_process.SharedProcessOutput raise {
      let (reader, output) = @async_process.read_from_process()
      group.spawn_bg(() => copy_child_output(reader, writer))
      output
    }
    status = match context.outputs {
      Merged(writer) => {
        let output = pipe_to(writer)
        defer output.close()
        launch_external(argv, context, stdin?, stdout=output, stderr=output)
      }
      Separate(out, err) => {
        let stdout = out.map(pipe_to)
        defer (if stdout is Some(handle) { handle.close() })
        let stderr = err.map(pipe_to)
        defer (if stderr is Some(handle) { handle.close() })
        launch_external(argv, context, stdin?, stdout?, stderr?)
      }
    }
  }
  normalize_status(status, context)
}
