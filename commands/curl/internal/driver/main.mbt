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
  compact~ : Bool = false,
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
      if show_progress && !compact {
        @stdio.stderr.text.write(
          "  % Total    % Received  Average Speed   Time    Time     Time  Current\n",
        )
      }
    @download.Progress(received~, content_length~) if show_progress => {
      if compact {
        if interactive {
          @stdio.stderr.text.write("#")
        }
        return
      }
      let text = progress_text(received, content_length, interactive, false)
      if text != "" {
        @stdio.stderr.text.write(text)
      }
    }
    @download.Completed(received~, content_length~) if show_progress =>
      @stdio.stderr.text.write(
        if compact {
          "######################################################################## 100.0%\n"
        } else {
          progress_text(received, content_length, interactive, true)
        },
      )
    _ => ()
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
  slot? : OutputName,
  info~ : TransferInfo = TransferInfo::new(""),
) -> Int32 {
  let scheme = url.split(":").next().unwrap().to_lower().to_owned()
  if options.schemes is Some(allowed) && !allowed.contains(scheme) {
    if options.global.report_errors() {
      @stdio.stderr.text.write(
        "curl: (1) Protocol \"" + scheme + "\" is disabled\n",
      )
    }
    return 1
  }
  guard output_for(options, url, index, slot?) is Some(output) else { return 0 }
  let offset = match (options.resume_at, output) {
    (Some(Offset(n)), _) => n
    (Some(Automatic), @download.FileOutput(path~, ..)) => {
      let path = @platform.normalize_input_separators(path)
      if @fs.exists(path) {
        @fs.file_size(path)
      } else {
        0L
      }
    }
    _ => 0L
  }
  let output = match output {
    @download.FileOutput(path~, ..) if offset > 0L => {
      let file = @fsops.open_output(path, AppendOrCreate) catch {
        _ => raise OutputSetupError("cannot open '" + path + "'")
      }
      file.close()
      info.filename = path
      @download.FileOutput(
        path~,
        mode=Append,
        content_disposition=false,
        remove_on_error=false,
      )
    }
    _ => output
  }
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
            info.observe(event)
            observe_transfer(
              None,
              false,
              false,
              event,
              silent=options.global.silent,
            )
          },
          range?=if offset > 0L {
            Some(@download.ByteRange::parse(offset.to_string() + "-").0)
          } else {
            options.range
          },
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
        if !message.is_empty() && options.global.report_errors() {
          @stdio.stderr.text.write("curl: (\{code}) \{message}\n")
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
          if options.global.report_errors() {
            @stdio.stderr.text.write(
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
  let request = request_options(options, url, body, jar, offset)
  info.verb = method_name(request.request_method)
  if options.global.verbose {
    let target = options.target.unwrap_or_else(() => {
      let parsed = @netops.parse_absolute_url(url) catch { _ => return "/" }
      parsed.request_target()
    })
    @stdio.stderr.text.write(
      "> " +
      info.verb +
      " " +
      target +
      " HTTP/" +
      (if options.http_version is Http10 { "1.0" } else { "1.1" }) +
      "\r\n",
    )
  }
  transfer_http(options, url, output, request, info, dump?, etag?)
}

///|
async fn run(options : Options, url_offset~ : Int32 = 0) -> Int32 {
  if options.version {
    @stdio.stdout.text.write("curl \{MODULE_VERSION}\n")
    return 0
  }
  if options.help {
    @stdio.stdout.text.write(metadata_help())
    return 0
  }
  if options.urls.is_empty() {
    if @env.args().length() > 1 {
      @stdio.stderr.text.write("curl: (2) no URL specified\n")
    }
    @stdio.stderr.text.write(
      "curl: try 'curl --help' or 'curl --manual' for more information\n",
    )
    return 2
  }
  if !options.forms.is_empty() {
    multipart(options) catch {
      UsageError(message) => {
        @stdio.stderr.text.write("curl: option error: " + message + "\n")
        return 2
      }
      _ => {
        if options.global.report_errors() {
          @stdio.stderr.text.write(
            "curl: (26) Failed to open/read local data from file/application\n",
          )
        }
        return 26
      }
    }
  }
  if options.time_cond is Some(arg) {
    let header = time_condition(arg) catch {
      _ => {
        if !options.global.silent {
          @stdio.stderr.text.write("curl: invalid time condition\n")
        }
        return 2
      }
    }
    if !@netops.has_header(options.headers, header.name) {
      options.headers.push(header)
    }
  }
  if options.write_out is Some(format) && format.strip_prefix("@") is Some(file) {
    options.write_out = Some(
      config_text(file.to_owned()) catch {
        _ => {
          @stdio.stderr.text.write(
            "curl: Failed to open " + file.to_owned() + "\n",
          )
          return 26
        }
      },
    )
  }
  if options.etag_compare is Some(path) {
    if etag_condition(path, options.global.silent) is Some(header) {
      options.headers.push(header)
    }
  }
  let etag = match options.etag_save {
    None => None
    Some(path) => {
      guard EntityTagOutput::open(path, options) is Some(output) else {
        if options.global.report_errors() {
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
  fn stopped() -> Bool {
    options.global.fail_early && status != 0
  }
  let mut started = 0L
  // A shared jar, header file or stdin needs ordered access.
  let parallel = options.global.parallel &&
    jar is None &&
    dump is None &&
    etag is None &&
    !options.uploads.contains("-")
  let slots = @semaphore.Semaphore(options.global.concurrency)
  let hosts : Map[String, @semaphore.Semaphore] = Map([])
  async fn execute(index : Int32, url : String, slot : OutputName) -> Unit {
    let info = TransferInfo::new(url)
    let code = transfer_one(
      options,
      url,
      index,
      jar,
      dump?,
      etag?,
      slot~,
      info~,
    )
    if options.write_out is Some(format) {
      info.write_out(format, code, url, url_offset + index)
    }
    if options.cookie_jar is Some(path) && jar is Some(jar) {
      // Cookie-jar persistence does not change curl's transfer status.
      jar.save(path) catch {
        _ => ()
      }
    }
    if !stopped() {
      status = code
    }
  }
  @async.with_task_group(group => {
    for index, original in options.urls {
      let urls = expand_urls(original, options.globoff) catch {
        UsageError(reason) => {
          if options.global.report_errors() {
            @stdio.stderr.text.write("curl: (3) " + reason + "\n")
          }
          status = 3
          return
        }
        err => raise err
      }
      for (expanded, captures) in urls {
        let slot = match options.outputs.get(index).unwrap_or(Stdout) {
          Named(template) if !captures.is_empty() => {
            let mut path = template
            for j = captures.length(); j > 0; j = j - 1 {
              path = path.replace_all(
                old="#" + j.to_string(),
                new=captures[j - 1],
              )
            }
            Named(path)
          }
          other => other
        }
        let url = default_protocol(expanded, options.default_scheme)
        if parallel {
          slots.acquire()
          if stopped() {
            slots.release()
            return
          }
          group.spawn_bg(() => {
            defer slots.release()
            if options.global.per_host > 0 {
              let origin = @netops.parse_absolute_url(url).origin_key() catch {
                _ => ""
              }
              let host = hosts.get_or_init(origin, () => {
                @semaphore.Semaphore(options.global.per_host)
              })
              host.acquire()
              defer host.release()
              if stopped() {
                return
              }
              execute(index, url, slot)
            } else {
              execute(index, url, slot)
            }
          })
        } else {
          if options.interval > 0 && started != 0L {
            let remaining = started + options.interval.to_int64() - @async.now()
            if remaining > 0L {
              @async.sleep(remaining.to_int())
            }
          }
          started = @async.now()
          execute(index, url, slot)
          if stopped() {
            return
          }
        }
      }
    }
  })
  if options.outputs.length() > options.urls.length() && !options.global.silent {
    @stdio.stderr.text.write("Warning: Got more output options than URLs\n")
  }
  status
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args is ["--version" | "-V"] {
    @stdio.stdout.text.write("curl \{MODULE_VERSION}\n")
    return
  }
  if metadata_args is ["--help" | "-h"] {
    @stdio.stdout.text.write(metadata_help())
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
      @stdio.stderr.text.write(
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
      @stdio.stderr.text.write(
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
      @stdio.stderr.text.write("curl: option error: \{message}\n")
      @env.exit(2)
      return
    }
    error => {
      @stdio.stderr.text.write(
        "curl: option error: " + error.to_string() + "\n",
      )
      @env.exit(2)
      return
    }
  }
  data.groups.push(options)
  let mut status = 0
  let mut url_offset = 0
  for group in data.groups {
    status = run(group, url_offset~) catch {
      OutputSetupError(detail) =>
        output_setup_failure(
          group, 23, detail, "Failed writing received data to disk/application",
        )
      RemoteNameError(code, reason) =>
        output_setup_failure(
          group, code, "Failed to extract a filename from the URL to use for storage",
          reason,
        )
      err => raise err
    }
    url_offset += group.urls.length()
    if group.help || group.version || (status != 0 && group.global.fail_early) {
      break
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
