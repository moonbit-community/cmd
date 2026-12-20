///|
#derive(ToJson)
priv struct BenchmarkInvocation {
  program : String
  args : Array[String]
  cwd : String
  environment : Map[String, String]
  stdin_path : String
}

///|
#derive(ToJson)
priv struct ProcessObservation {
  elapsed_us : Double
  status : Int32?
  timed_out : Bool
  error : String?
}

///|
// Redirect setup is outside timing; process startup, IO, flush and exit are in
// the measured call. Public process.run waits for direct-child termination even
// when cancelled. Failed or timed-out observations never supply passing samples.
async fn measure_invocation(
  invocation : BenchmarkInvocation,
  stdout_path : String,
  stderr_path : String,
  timeout_ms : Int32,
) -> ProcessObservation {
  let output = @process.redirect_to_file(stdout_path)
  defer output.close()
  let errors = @process.redirect_to_file(stderr_path)
  defer errors.close()
  let input = @process.redirect_from_file(invocation.stdin_path)
  defer input.close()
  let started = @bench.monotonic_clock_start()
  let mut error = None
  let status = @async.with_timeout_opt(timeout_ms, () => {
    @process.run(
      invocation.program,
      invocation.args,
      stdin=Shared(input),
      stdout=Shared(output),
      stderr=Shared(errors),
      cwd=invocation.cwd[:],
      extra_env=invocation.environment,
      no_console_window=true,
      cancel_handler=@process.hard_cancel(),
    ).exit_code
  }) catch {
    failure => {
      error = Some(failure.to_string())
      None
    }
  }
  {
    elapsed_us: @bench.monotonic_clock_end(started),
    status,
    timed_out: status is None && error is None,
    error,
  }
}
