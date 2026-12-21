///|
fn retryable_http_status(status : Int32) -> Bool {
  match status {
    408 | 429 | 500 | 502 | 503 | 504 | 522 | 524 => true
    _ => false
  }
}

///|
fn can_retry(
  options : Options,
  kind : @netops.TransferErrorKind,
  status : Int32?,
) -> Bool {
  if options.retry_all_errors {
    return kind != @netops.InputFailure && kind != @netops.OutputFailure
  }
  match kind {
    @netops.HttpStatusFailure =>
      status.map(retryable_http_status).unwrap_or(false)
    @netops.ConnectionFailure => options.retry_connection_refused
    @netops.TimeoutFailure => true
    _ => false
  }
}

///|
fn reports_retry_error(
  options : Options,
  kind : @netops.TransferErrorKind,
) -> Bool {
  options.global.report_errors() &&
  (
    !(kind is (@netops.HttpStatusFailure | @netops.AuthenticationFailure)) ||
    !(options.fail is Allow)
  )
}

///|
fn error_message(
  kind : @netops.TransferErrorKind,
  message : String,
  context : @netops.TransferFailureContext?,
) -> String {
  if kind == @netops.EmptyReplyFailure {
    return "Empty reply from server"
  }
  if kind == @netops.PartialBodyFailure &&
    context is Some({ framing: Some(Chunked), .. }) {
    return "transfer closed with outstanding read data remaining"
  }
  if kind == @netops.UnsupportedProtocol &&
    message.strip_prefix("unsupported protocol '") is Some(rest) &&
    rest.strip_suffix("'") is Some(scheme) {
    return "Protocol \"\{scheme}\" not supported"
  }
  if kind == @netops.PartialBodyFailure &&
    context is Some(context) &&
    context.framing is Some(@netops.FixedLength(expected)) &&
    context.received_bytes < expected {
    return "end of response with \{expected - context.received_bytes} bytes missing"
  }
  message
}

///|
fn retry_delay(options : Options, attempt : Int32) -> Int32 {
  if options.retry_delay_ms > 0 {
    return options.retry_delay_ms
  }
  let exponent = (attempt - 1).clamp(min=0, max=10)
  (1000 << exponent).min(600_000)
}

///|
priv struct TransferOutput {
  original : @download.TransferOutput
  mut opened_path : String?
}

///|
fn TransferOutput::for_attempt(
  self : TransferOutput,
) -> @download.TransferOutput {
  match (self.original, self.opened_path) {
    (@download.FileOutput(..), Some(path)) =>
      @download.FileOutput(
        path~,
        mode=@download.Append,
        content_disposition=false,
        remove_on_error=false,
      )
    (@download.FileOutput(path~, mode~, content_disposition~, ..), None) =>
      @download.FileOutput(
        path~,
        mode~,
        content_disposition~,
        remove_on_error=false,
      )
    (output, _) => output
  }
}

///|
fn TransferOutput::observe(
  self : TransferOutput,
  event : @download.TransferEvent,
) -> Unit {
  if event is @download.OutputStarted(path=Some(path), ..) {
    self.opened_path = Some(path)
  }
}

///|
async fn TransferOutput::reset_for_retry(self : TransferOutput) -> Unit {
  if self.opened_path is Some(path) {
    let path = @platform.normalize_input_separators(path)
    // Released fs APIs reset by pathname; this does not pin the prior handle's
    // identity across replacement or rename races.
    if @fs.kind(path, follow_symlink=true) == Regular {
      let file = @fs.open(path, mode=WriteOnly, create_mode=TruncateExisting)
      file.close()
    }
  }
}

///|
async fn TransferOutput::cleanup_after_failure(self : TransferOutput) -> Unit {
  if self.original is @download.FileOutput(remove_on_error=true, ..) &&
    self.opened_path is Some(path) {
    let path = @platform.normalize_input_separators(path)
    try {
      if @fs.kind(path, follow_symlink=true) == Regular {
        @fsops.remove_file_if_exists(path)
      }
    } catch {
      _ => ()
    }
  }
}

///|
async fn transfer_http(
  options : Options,
  url : String,
  output : @download.TransferOutput,
  request : @download.Options,
  info : TransferInfo,
  dump? : HeaderDump,
  etag? : EntityTagOutput,
) -> Int32 {
  let transfer_output : TransferOutput = {
    original: output,
    opened_path: None,
  }
  let show_progress = options.global.progress_meter &&
    !options.global.silent &&
    !(output is @download.StandardOutput &&
    @platform.terminal_output_enabled(@platform.IfTerminal, @platform.Stdout))
  let stderr_terminal = show_progress &&
    @platform.terminal_output_enabled(@platform.IfTerminal, @platform.Stderr)
  let started = @async.now()
  fn next_delay() -> Int32? {
    guard request.resume_from is None && info.retries < options.retry_count else {
      return None
    }
    let delay = retry_delay(options, info.retries + 1)
    if options.retry_max_time_ms is Some(limit) &&
      @async.now() - started + delay.to_int64() >= limit.to_int64() {
      return None
    }
    Some(delay)
  }
  for ;; {
    if request.cookie_jar is Some(jar) {
      for source in options.cookies {
        if source == "" || source.contains("=") {
          continue
        }
        let complete = if source == "-" {
          jar.load_bytes(
            @stdio.stdin.read_all(),
            junk_session=options.junk_session,
          )
        } else {
          jar.load(source, junk_session=options.junk_session) catch {
            _ => true // Curl treats unreadable cookie inputs as an empty source.
          }
        }
        if !complete {
          if options.global.report_errors() {
            @stdio.stderr.text.write(
              "curl: (100) A value or data field grew larger than allowed\n",
            )
          }
          return 100
        }
      }
    }
    let (delay, warning) = try
      @download.transfer(url, transfer_output.for_attempt(), request, observer=event => {
        info.observe(event)
        if options.global.verbose &&
          event is @download.ResponseHeader(bytes, ..) {
          @stdio.stderr.text.write("< ")
          @stdio.stderr.write(bytes)
        }
        if options.low_time > 0 &&
          options.low_speed > 0L &&
          event is @download.Progress(received~, ..) {
          let elapsed = @async.now() - info.started
          if elapsed >= options.low_time.to_int64() &&
            received.to_double() * 1000.0 <
            options.low_speed.to_double() * elapsed.to_double() {
            raise @netops.transfer_error(TimeoutFailure, "Operation too slow")
          }
        }
        transfer_output.observe(event)
        observe_transfer(
          dump,
          show_progress,
          stderr_terminal,
          event,
          silent=options.global.silent,
          compact=options.global.compact_progress,
          etag?,
        )
      })
    catch {
      @netops.TransferError(kind~, message~, status~, context~) => {
        if request.resume_from is Some(_) && kind == @netops.ProtocolFailure {
          if options.global.report_errors() {
            @stdio.stderr.text.write("curl: (33) " + message + "\n")
          }
          return 33
        }
        let diagnostic = match (kind, status) {
          (
            @netops.HttpStatusFailure
            | @netops.AuthenticationFailure,
            Some(status),
          ) => "The requested URL returned error: \{status}"
          _ => error_message(kind, message, context)
        }
        guard can_retry(options, kind, status) && next_delay() is Some(delay) else {
          transfer_output.cleanup_after_failure()
          let code = exit_code(kind)
          if !diagnostic.is_empty() && options.global.report_errors() {
            @stdio.stderr.text.write("curl: (\{code}) \{diagnostic}\n")
          }
          return code
        }
        if reports_retry_error(options, kind) {
          let code = exit_code(kind)
          @stdio.stderr.text.write("curl: (\{code}) \{diagnostic}\n")
        }
        (delay, message)
      }
      err => {
        transfer_output.cleanup_after_failure()
        if options.global.report_errors() {
          @stdio.stderr.text.write("curl: (1) \{err}\n")
        }
        return 1
      }
    } noraise {
      result => {
        let failed_with_body = options.fail is KeepBody && result.status >= 400
        if failed_with_body && options.global.report_errors() {
          @stdio.stderr.text.write(
            "curl: (22) The requested URL returned error: \{result.status}\n",
          )
        }
        guard retryable_http_status(result.status) &&
          next_delay() is Some(delay) else {
          if failed_with_body {
            transfer_output.cleanup_after_failure()
            return 22
          }
          return 0
        }
        (delay, "server returned HTTP status \{result.status} \{result.reason}")
      }
    }
    if !options.global.silent {
      @stdio.stderr.text.write(
        "Warning: transient problem: \{warning}. Retrying...\n",
      )
    }
    transfer_output.reset_for_retry() catch {
      error => {
        transfer_output.cleanup_after_failure()
        if options.global.report_errors() {
          @stdio.stderr.text.write(
            "curl: (23) cannot reset output for retry: \{error}\n",
          )
        }
        return 23
      }
    }
    @async.sleep(delay)
    info.retries += 1
  }
}
