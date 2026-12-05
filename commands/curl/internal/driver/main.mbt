///|
fn has_header(headers : ArrayView[@netops.HttpHeader], name : String) -> Bool {
  let normalized = name.to_lower()
  for header in headers {
    if header.name.to_lower() == normalized {
      return true
    }
  }
  false
}

///|
fn request_method(
  options : Options,
  body : @netops.RequestBody,
) -> @netops.HttpMethod {
  match options.request_method {
    Some(request) => request
    None if options.head => @netops.Head
    None if body is (@netops.FileBody(_) | @netops.StdinBody) => @netops.Put
    None if body is @netops.BytesBody(_) => @netops.Post
    None => @netops.Get
  }
}

///|
fn proxy_for(options : Options, url : String) -> String? {
  let no_proxy = match options.no_proxy {
    Some(value) => Some(value)
    None =>
      match @env.get_env_var("NO_PROXY") {
        Some(value) => Some(value)
        None => @env.get_env_var("no_proxy")
      }
  }
  if @download.proxy_bypassed(url, no_proxy, utf8_hosts=utf8_hosts()) {
    return None
  }
  if options.proxy_url is Some(value) {
    return if value == "" { None } else { Some(value) }
  }
  let name = if url.to_lower().has_prefix("https://") {
    "https_proxy"
  } else {
    "http_proxy"
  }
  match @env.get_env_var(name) {
    Some(value) => Some(value)
    None if name == "https_proxy" =>
      match @env.get_env_var("HTTPS_PROXY") {
        Some(value) => Some(value)
        None =>
          match @env.get_env_var("ALL_PROXY") {
            Some(value) => Some(value)
            None => @env.get_env_var("all_proxy")
          }
      }
    None =>
      match @env.get_env_var("ALL_PROXY") {
        Some(value) => Some(value)
        None => @env.get_env_var("all_proxy")
      }
  }
}

///|
fn exit_code(kind : @netops.TransferErrorKind) -> Int32 {
  match kind {
    @netops.UnsupportedProtocol => 1
    @netops.InvalidMethod | @netops.ProtocolFailure => 2
    @netops.InvalidUrl => 3
    @netops.ProxyFailure => 5
    @netops.ConnectionFailure => 7
    @netops.MalformedReplyFailure => 8
    @netops.PartialBodyFailure => 18
    @netops.FileSizeFailure => 63
    @netops.HttpStatusFailure | @netops.AuthenticationFailure => 22
    @netops.OutputFailure => 23
    @netops.UploadFailure => 25
    @netops.InputFailure => 26
    @netops.RewindFailure => 65
    @netops.TimeoutFailure => 28
    @netops.RedirectFailure => 47
    @netops.ReceiveFailure => 56
    @netops.EmptyReplyFailure => 52
    @netops.TlsFailure => 60
  }
}

///|
fn progress_text(
  received : Int64,
  content_length : Int64?,
  interactive : Bool,
  completed : Bool,
) -> String {
  let percent = match content_length {
    Some(total) if total > 0L =>
      (received.to_double() * 100.0 / total.to_double())
      .clamp(min=0.0, max=100.0)
      .to_int()
    _ => 0
  }
  if interactive {
    "\r\{percent}% \{received}" + (if completed { "\n" } else { "\u{1b}[K" })
  } else if completed {
    "\{percent}% \{received}\n"
  } else {
    ""
  }
}

///|
async fn observe_transfer(
  dump : HeaderDump?,
  show_progress : Bool,
  interactive : Bool,
  event : @download.TransferEvent,
  silent~ : Bool,
  etag? : EntityTagOutput,
) -> Unit {
  match event {
    @download.OutputWarning(message) if !silent =>
      config_diagnostic(message, prefix=b"Warning: ")
    @download.ResponseHeader(bytes, status~) => {
      if dump is Some(dump) {
        dump.write(bytes)
      }
      if etag is Some(output) && status >= 200 && status < 400 {
        output.header(bytes)
      }
    }
    @download.ResponseStarted(..) =>
      if show_progress {
        @stdio.stderr.write(
          "  % Total    % Received  Average Speed   Time    Time     Time  Current\n",
        )
      }
    @download.Progress(received~, content_length~) if show_progress => {
      let text = progress_text(received, content_length, interactive, false)
      if text != "" {
        @stdio.stderr.write(text)
      }
    }
    @download.Completed(received~, content_length~) if show_progress =>
      @stdio.stderr.write(
        progress_text(received, content_length, interactive, true),
      )
    _ => ()
  }
}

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
  (!options.silent || options.show_error) &&
  (
    ![@netops.HttpStatusFailure, @netops.AuthenticationFailure].contains(kind) ||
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
        @fs.remove(path)
      }
    } catch {
      _ => ()
    }
  }
}

///|
async fn transfer_one(
  options : Options,
  url : String,
  index : Int32,
  jar : @download.CookieJar?,
  dump? : HeaderDump,
  etag? : EntityTagOutput,
) -> Int32 {
  guard output_for(options, url, index) is Some(output) else { return 0 }
  let upload = match options.uploads.get(index) {
    Some("") => None
    path => path
  }
  if url.length() >= 5 && url[:5].to_lower() == "file:" {
    try {
      let transfer = () => {
        @download.transfer_file(
          url,
          output,
          head=options.head,
          show_headers=options.show_headers,
          max_file_size=options.max_file_size,
          receive_header?=dump.map(dump => bytes => dump.write(bytes)),
          observer=event => {
            observe_transfer(None, false, false, event, silent=options.silent)
          },
          range?=options.range,
          path_as_is=options.path_as_is,
          upload_file=upload,
        )
      }
      if options.max_time_ms is Some(limit) {
        @async.with_timeout(limit, transfer)
      } else {
        transfer()
      }
    } catch {
      error => {
        let (code, message) = match error {
          @download.FileTransferError(code, message) => (code, message)
          @netops.TransferError(kind~, message~, ..) =>
            (exit_code(kind), message)
          @async.TimeoutError => (28, "Operation timed out")
          other => (37, other.to_string())
        }
        if !message.is_empty() && (!options.silent || options.show_error) {
          @stdio.stderr.write("curl: (\{code}) \{message}\n")
        }
        return code
      }
    }
    return 0
  }
  let initial_body = match upload {
    Some("-") => @netops.StdinBody
    Some(path) => @netops.FileBody(path)
    None => options.body
  }
  let (url, body) = match initial_body {
    @netops.BytesBody(data) if options.get => {
      let end = data.find(b"\x00").unwrap_or(data.length())
      let query = query_text(data[:end]) catch {
        _ => {
          if !options.silent || options.show_error {
            @stdio.stderr.write(
              "curl: (3) URL rejected: Malformed input to a URL function\n",
            )
          }
          return 3
        }
      }
      (append_query(url, query), @netops.EmptyBody)
    }
    body =>
      (
        match options.query {
          Some(query) => append_query(url, query)
          None => url
        },
        body,
      )
  }
  let headers : Array[@netops.HttpHeader] = []
  if options.user_agent != Some("") &&
    !has_header(options.headers, "user-agent") &&
    !options.suppressed_headers.contains("user-agent") {
    headers.push(
      @netops.http_header(
        "User-Agent",
        options.user_agent.unwrap_or("curl/8.22.0"),
      ),
    )
  }
  headers.append(options.headers)
  let explicit_cookies = options.cookies.filter(value => value.contains("="))
  let cookie_data = if explicit_cookies.is_empty() {
    None
  } else {
    Some(explicit_cookies.join("; "))
  }
  if !has_header(headers, "accept") &&
    !options.suppressed_headers.contains("accept") {
    headers.push(
      @netops.http_header(
        "Accept",
        if options.json {
          "application/json"
        } else {
          "*/*"
        },
      ),
    )
  }
  if options.json &&
    !has_header(headers, "content-type") &&
    !options.suppressed_headers.contains("content-type") {
    headers.push(@netops.http_header("Content-Type", "application/json"))
  }
  let transfer_output : TransferOutput = {
    original: output,
    opened_path: None,
  }
  let stdout_terminal = @platform.terminal_output_enabled(
    @platform.IfTerminal,
    @platform.Stdout,
  )
  let stderr_terminal = @platform.terminal_output_enabled(
    @platform.IfTerminal,
    @platform.Stderr,
  )
  let writes_stdout = match output {
    @download.StandardOutput => true
    _ => false
  }
  let show_progress = options.progress_meter &&
    !options.silent &&
    !(writes_stdout && stdout_terminal)
  let mut attempt = 0
  let retry_started = @async.now()
  let (basic_user, basic_password) = match options.user {
    Some(value) =>
      match value.split_once(":") {
        Some((user, password)) =>
          (Some(user.to_owned()), Some(password.to_owned()))
        None => (Some(value), None)
      }
    None => (None, None)
  }
  for ;; {
    if jar is Some(jar) {
      for source in options.cookies {
        if source == "" || source.contains("=") {
          continue
        }
        let complete = if source == "-" {
          jar.load_bytes(@stdio.stdin.read_all().binary())
        } else {
          jar.load(source) catch {
            _ => true // Curl treats unreadable cookie inputs as an empty source.
          }
        }
        if !complete {
          if !options.silent || options.show_error {
            @stdio.stderr.write(
              "curl: (100) A value or data field grew larger than allowed\n",
            )
          }
          return 100
        }
      }
    }
    let proxy_url = proxy_for(options, url)
    let result = try
      @download.transfer(
        url,
        transfer_output.for_attempt(),
        @download.options(
          utf8_hosts=utf8_hosts(),
          path_as_is=options.path_as_is,
          show_headers=options.show_headers,
          head_response=options.head,
          request_method=request_method(options, body),
          http_version=options.http_version,
          headers~,
          range?=options.range,
          suppressed_headers=options.suppressed_headers,
          body~,
          redirects=if options.location {
            @download.FollowRedirects(
              if options.max_redirects == -1 {
                2147483647
              } else {
                options.max_redirects
              },
            )
          } else {
            @download.NoRedirects
          },
          preserve_method_on_redirect=options.request_method is Some(_),
          keep_post=options.keep_post,
          referer?=options.referer,
          auto_referer=options.auto_referer,
          verify_tls=!options.insecure,
          proxy_url?,
          connect_timeout_ms=options.connect_timeout_ms,
          idle_timeout_ms=options.idle_timeout_ms,
          max_time_ms?=options.max_time_ms,
          max_file_size=options.max_file_size,
          ignore_content_length=options.ignore_content_length,
          fail_on_http_error=options.fail is DropBody,
          cookie_jar?=jar,
          cookie_data?,
          basic_user?,
          basic_password?,
        ),
        observer=event => {
          transfer_output.observe(event)
          observe_transfer(
            dump,
            show_progress,
            stderr_terminal,
            event,
            silent=options.silent,
            etag?,
          )
        },
      )
    catch {
      @netops.TransferError(kind~, message~, status~, context~) => {
        let diagnostic = match (kind, status) {
          (
            @netops.HttpStatusFailure
            | @netops.AuthenticationFailure,
            Some(status),
          ) => "The requested URL returned error: \{status}"
          _ => error_message(kind, message, context)
        }
        if attempt < options.retry_count && can_retry(options, kind, status) {
          let next_attempt = attempt + 1
          let retry_delay = retry_delay(options, next_attempt)
          let elapsed = @async.now() - retry_started
          if options.retry_max_time_ms is None ||
            elapsed + retry_delay.to_int64() <
            options.retry_max_time_ms.unwrap().to_int64() {
            attempt = next_attempt
            if reports_retry_error(options, kind) {
              let code = exit_code(kind)
              @stdio.stderr.write("curl: (\{code}) \{diagnostic}\n")
            }
            if !options.silent {
              @stdio.stderr.write(
                "Warning: transient problem: \{message}. Retrying...\n",
              )
            }
            transfer_output.reset_for_retry() catch {
              error => {
                transfer_output.cleanup_after_failure()
                if !options.silent || options.show_error {
                  @stdio.stderr.write(
                    "curl: (23) cannot reset output for retry: \{error}\n",
                  )
                }
                return 23
              }
            }
            @async.sleep(retry_delay)
            continue
          }
        }
        transfer_output.cleanup_after_failure()
        let code = exit_code(kind)
        if !diagnostic.is_empty() && (!options.silent || options.show_error) {
          @stdio.stderr.write("curl: (\{code}) \{diagnostic}\n")
        }
        return code
      }
      err => {
        transfer_output.cleanup_after_failure()
        if !options.silent || options.show_error {
          @stdio.stderr.write("curl: (1) \{err}\n")
        }
        return 1
      }
    } noraise {
      value => value
    }
    let failed_with_body = options.fail is KeepBody && result.status >= 400
    if failed_with_body && (!options.silent || options.show_error) {
      @stdio.stderr.write(
        "curl: (22) The requested URL returned error: \{result.status}\n",
      )
    }
    if attempt < options.retry_count && retryable_http_status(result.status) {
      let next_attempt = attempt + 1
      let delay = retry_delay(options, next_attempt)
      let elapsed = @async.now() - retry_started
      if options.retry_max_time_ms is None ||
        elapsed + delay.to_int64() <
        options.retry_max_time_ms.unwrap().to_int64() {
        attempt = next_attempt
        if !options.silent {
          @stdio.stderr.write(
            "Warning: transient problem: server returned HTTP status \{result.status} \{result.reason}. Retrying...\n",
          )
        }
        transfer_output.reset_for_retry() catch {
          error => {
            transfer_output.cleanup_after_failure()
            if !options.silent || options.show_error {
              @stdio.stderr.write(
                "curl: (23) cannot reset output for retry: \{error}\n",
              )
            }
            return 23
          }
        }
        @async.sleep(delay)
        continue
      }
    }
    if failed_with_body {
      transfer_output.cleanup_after_failure()
      return 22
    }
    return 0
  }
}

///|
async fn run(options : Options) -> Int32 {
  if options.version {
    @stdio.stdout.write("curl \{MODULE_VERSION}\n")
    return 0
  }
  if options.help {
    @stdio.stdout.write(metadata_help())
    return 0
  }
  if options.urls.is_empty() {
    if @env.args().length() > 1 {
      @stdio.stderr.write("curl: (2) no URL specified\n")
    }
    @stdio.stderr.write(
      "curl: try 'curl --help' or 'curl --manual' for more information\n",
    )
    return 2
  }
  if options.etag_compare is Some(path) {
    if etag_condition(path, options.silent) is Some(header) {
      options.headers.push(header)
    }
  }
  let etag = match options.etag_save {
    None => None
    Some(path) => {
      guard EntityTagOutput::open(path, options) is Some(output) else {
        if !options.silent || options.show_error {
          config_diagnostic("no transfer performed")
        }
        return 26
      }
      Some(output)
    }
  }
  defer (if etag is Some(output) { output.close() })
  let dump = match options.dump_header {
    Some(path) => Some(HeaderDump::open(path, options.create_dirs))
    None => None
  }
  defer (if dump is Some(dump) { dump.close() })
  let jar = if options.cookies.is_empty() && options.cookie_jar is None {
    None
  } else {
    Some(@download.CookieJar::new())
  }
  let mut status = 0
  for index, url in options.urls {
    status = transfer_one(options, url, index, jar, dump?, etag?)
    if options.cookie_jar is Some(path) && jar is Some(jar) {
      jar.save(path) catch {
        // Like curl, cookie-jar persistence does not change transfer status.
        _ => ()
      }
    }
    if status != 0 && options.fail_early {
      return status
    }
  }
  if options.outputs.length() > options.urls.length() && !options.silent {
    @stdio.stderr.write("Warning: Got more output options than URLs\n")
  }
  status
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args is ["--version" | "-V"] {
    @stdio.stdout.write("curl \{MODULE_VERSION}\n")
    return
  }
  if metadata_args is ["--help" | "-h"] {
    @stdio.stdout.write(metadata_help())
    return
  }
  let file_headers : Set[Int32] = Set([])
  let data = RequestData::new()
  let initial = default_options()
  let options = parse_options(
    configured_arguments(@env.args()[1:], file_headers~, data~, options=initial),
    file_headers~,
    data~,
    options=initial,
  ) catch {
    ConfigOptionError(option, reason) => {
      @stdio.stderr.write(
        "curl: option " +
        option +
        ": " +
        reason +
        "\ncurl: try 'curl --help' or 'curl --manual' for more information\n",
      )
      @env.exit(
        if reason == "error encountered when reading a file" {
          26
        } else {
          2
        },
      )
      return
    }
    OptionConflict(option) => {
      @stdio.stderr.write(
        "curl: option " +
        option +
        ": is badly used here\ncurl: try 'curl --help' or 'curl --manual' for more information\n",
      )
      @env.exit(2)
      return
    }
    MethodConflict(requested, earlier, quiet~) => {
      if !quiet {
        warn_method_conflict(requested, earlier)
      }
      @env.exit(2)
      return
    }
    UsageError(message) => {
      @stdio.stderr.write("curl: option error: \{message}\n")
      @env.exit(2)
      return
    }
    error => {
      @stdio.stderr.write("curl: option error: " + error.to_string() + "\n")
      @env.exit(2)
      return
    }
  }
  let status = run(options) catch {
    OutputSetupError(detail) =>
      output_setup_failure(
        options, 23, detail, "Failed writing received data to disk/application",
      )
    RemoteNameError(code, reason) =>
      output_setup_failure(
        options, code, "Failed to extract a filename from the URL to use for storage",
        reason,
      )
    err => raise err
  }
  if status != 0 {
    @env.exit(status)
  }
}
