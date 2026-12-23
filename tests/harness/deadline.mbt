///|
pub(all) struct TimedRun {
  output : RunResult
  timed_out : Bool
  cleanup_error : String?
}

///|
/// Capture bytes as they arrive so a driver deadline retains partial output.
/// Cleanup covers the direct child; inherited descriptors in grandchildren are
/// not a process-tree ownership guarantee.
pub async fn run_with_deadline(
  program : String,
  args : Array[String],
  timeout_ms : Int32,
  stdin~ : Bytes = b"",
  cwd? : String,
  extra_env~ : Map[String, String] = Map([]),
  inherit_env~ : Bool = true,
  timings? : Map[String, Int64],
  read_stream~ : async (@process.ReadFromProcess) -> Bytes? = reader => {
    reader.read()
  },
) -> TimedRun {
  let stdout_buffer = @buffer.Buffer()
  let stderr_buffer = @buffer.Buffer()
  let mut exit_status = -1
  let mut cleanup_error : String? = None
  // Keep handles alive until the task group has finished cancelling pending
  // IO. Closing them from the group's body races Windows IO completion.
  let (input, writer) = @process.write_to_process()
  defer writer.close()
  let (reader_out, output) = @process.read_from_process()
  defer reader_out.close()
  let (reader_err, error_output) = @process.read_from_process()
  defer reader_err.close()
  let finished = @async.with_timeout_opt(timeout_ms, () => {
    @async.with_task_group(group => {
      let child = spawn(
        group,
        program,
        args,
        stdin=input,
        stdout=output,
        stderr=error_output,
        cwd?=cwd.map(value => value[:]),
        extra_env~,
        inherit_env~,
        no_console_window=true,
        cancel_handler=@process.hard_cancel(),
      )
      if timings is Some(times) {
        times["spawned"] = @async.now()
      }
      // The group waits for its child and both readers. On timeout the
      // process task handles cancellation and reaps the child before defers.
      group.add_defer(() => {
        exit_status = @async.protect_from_cancel(() => child.wait()) catch {
          error => {
            cleanup_error = Some(error.to_string())
            -1
          }
        }
      })
      let drain = async fn(reader, buffer : @buffer.Buffer, stream : String) {
        while read_stream(reader) is Some(bytes) {
          if timings is Some(times) && buffer.length() == 0 {
            times[stream + "_first"] = @async.now()
          }
          buffer.write_bytesview(bytes)
        }
        if timings is Some(times) {
          times[stream + "_eof"] = @async.now()
        }
      }
      group.spawn_bg(() => drain(reader_out, stdout_buffer, "stdout"))
      group.spawn_bg(() => drain(reader_err, stderr_buffer, "stderr"))
      group.spawn_bg(() => {
        defer writer.close()
        writer.write(stdin) catch {
          error =>
            match (@async.platform, error) {
              (
                Linux
                | MacOS,
                @io.WriterError::TransportError(
                  @os_error.OsError(_, raw_code=32, ..),
                  ..
                ),
              ) => ()
              (
                Windows,
                @io.WriterError::TransportError(
                  @os_error.OsError(_, raw_code=109, ..),
                  ..
                ),
              ) => ()
              (_, @io.WriterError::TransportError(@io.PipeClosed, ..)) => ()
              _ => raise error
            }
        }
      })
      // Observe exit independently of EOF. The protected wait above still
      // reaps a child cancelled by the deadline.
      if timings is Some(times) {
        ignore(child.wait())
        times["exited"] = @async.now()
      }
    })
  })
  {
    output: {
      status: exit_status,
      stdout: stdout_buffer.to_bytes(),
      stderr: stderr_buffer.to_bytes(),
    },
    timed_out: finished is None,
    cleanup_error,
  }
}
