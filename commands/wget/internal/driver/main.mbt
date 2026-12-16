///|
priv enum LogDestination {
  LogDisabled
  LogStderr
  LogFile(@fs.File)
}

///|
async fn LogDestination::write(self : LogDestination, text : String) -> Unit {
  match self {
    LogDisabled => ()
    LogStderr => @stdio.stderr.write(text)
    LogFile(file) => file.write(text)
  }
}

///|
fn LogDestination::close(self : LogDestination) -> Unit {
  match self {
    LogFile(file) => file.close()
    LogDisabled | LogStderr => ()
  }
}

///|
async fn open_log(options : Options) -> LogDestination {
  if options.quiet {
    return LogDisabled
  }
  match options.log_file {
    None => LogStderr
    Some(path) =>
      LogFile(
        @fs.open(
          path,
          mode=WriteOnly,
          append=options.append_log,
          create_mode=if options.append_log {
            OpenOrCreate
          } else {
            CreateOrTruncate
          },
        ),
      )
  }
}

///|
async fn read_url_file(path : String, options : Options) -> Array[String] {
  let text = if path == "-" {
    @stdio.stdin.read_all().text()
  } else {
    @fs.read_file(path).text()
  }
  if options.html_input {
    return html_links(text, options.base, None, 0).filter_map(link => {
      link.target
    })
  }
  let urls : Array[String] = []
  for line in text.split("\n") {
    let value = line.trim().to_owned()
    if value != "" && !value.has_prefix("#") {
      urls.push(
        if options.base is Some(url) {
          @netops.resolve_location(@netops.parse_absolute_url(url), value).to_url()
        } else {
          value
        },
      )
    }
  }
  urls
}

///|
fn two_digits(value : Int32) -> String {
  if value < 10 {
    "0\{value}"
  } else {
    value.to_string()
  }
}

///|
fn http_weekday(value : @time.Weekday) -> String {
  match value {
    Monday => "Mon"
    Tuesday => "Tue"
    Wednesday => "Wed"
    Thursday => "Thu"
    Friday => "Fri"
    Saturday => "Sat"
    Sunday => "Sun"
  }
}

///|
fn http_month(value : Int32) -> String {
  match value {
    1 => "Jan"
    2 => "Feb"
    3 => "Mar"
    4 => "Apr"
    5 => "May"
    6 => "Jun"
    7 => "Jul"
    8 => "Aug"
    9 => "Sep"
    10 => "Oct"
    11 => "Nov"
    12 => "Dec"
    _ => "Jan"
  }
}

///|
fn http_date(seconds : Int64) -> String raise {
  let value = @time.unix(seconds)
  "\{http_weekday(value.weekday())}, \{two_digits(value.day())} " +
  "\{http_month(value.month())} \{value.year()} " +
  "\{two_digits(value.hour())}:\{two_digits(value.minute())}:" +
  "\{two_digits(value.second())} GMT"
}

///|
async fn timestamp_header(path : String) -> @netops.HttpHeader? {
  if !@fs.exists(path) {
    return None
  }
  let (seconds, _) = @fs.mtime(path)
  Some(@netops.http_header("If-Modified-Since", http_date(seconds)))
}

///|
fn proxy_for(
  url : String,
  disabled : Bool,
  utf8_hosts : Bool,
  lookup_env~ : (String) -> String? = @env.get_env_var,
) -> String? {
  if disabled {
    return None
  }
  let no_proxy = match lookup_env("NO_PROXY") {
    Some(value) => Some(value)
    None => lookup_env("no_proxy")
  }
  if @download.proxy_bypassed(url, no_proxy, utf8_hosts~) {
    return None
  }
  let scheme_name = if url.to_lower().has_prefix("https://") {
    "https_proxy"
  } else {
    "http_proxy"
  }
  match lookup_env(scheme_name) {
    Some(value) => Some(value)
    None =>
      match lookup_env(scheme_name.to_upper()) {
        Some(value) => Some(value)
        None => lookup_env("all_proxy")
      }
  }
}

///|
fn exit_code(kind : @netops.TransferErrorKind) -> Int32 {
  match kind {
    @netops.HttpStatusFailure => 8
    @netops.AuthenticationFailure => 6
    @netops.TlsFailure => 5
    @netops.InputFailure
    | @netops.UploadFailure
    | @netops.RewindFailure
    | @netops.OutputFailure => 3
    @netops.UnsupportedProtocol | @netops.InvalidUrl => 1
    @netops.InvalidMethod
    | @netops.ProtocolFailure
    | @netops.RedirectFailure
    | @netops.FileSizeFailure => 7
    @netops.ConnectionFailure
    | @netops.ReceiveFailure
    | @netops.MalformedReplyFailure
    | @netops.EmptyReplyFailure
    | @netops.PartialBodyFailure
    | @netops.ProxyFailure
    | @netops.TimeoutFailure => 4
  }
}

///|
fn can_retry(
  options : Options,
  kind : @netops.TransferErrorKind,
  status : Int32?,
  message : String,
) -> Bool {
  if options.retry_host && kind == @netops.ConnectionFailure {
    return true
  }
  if !@download.retryable_failure(
      kind,
      status,
      retry_on_status=options.retry_http_statuses,
    ) {
    return false
  }
  kind != @netops.ConnectionFailure ||
  options.retry_connection_refused ||
  !message.to_lower().contains("refused")
}

///|
async fn output_for(
  options : Options,
  url : String,
  selected_name? : String,
  defer_resume~ : Bool = false,
) -> (@download.TransferOutput, String, Int64?) {
  if options.spider {
    return (@download.HeadersOnly, url, None)
  }
  match options.output_document {
    Some("-") => (@download.StandardOutput, "stdout", None)
    Some(path) =>
      (
        @download.FileOutput(
          path~,
          mode=@download.Append,
          content_disposition=false,
          remove_on_error=false,
        ),
        path,
        if options.continue_download {
          Some(@fs.file_size(path))
        } else {
          None
        },
      )
    None => {
      let path = local_path(options, url, selected_name)
      let disposition = options.content_disposition && selected_name is None
      if options.continue_download && !defer_resume && @fs.exists(path) {
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        let size = file.size()
        (
          @download.FileOutput(
            path~,
            mode=@download.Append,
            content_disposition=disposition,
            remove_on_error=false,
          ),
          path,
          Some(size),
        )
      } else {
        (
          @download.FileOutput(
            path~,
            mode=if options.no_clobber {
              @download.Exclusive
            } else if options.unlink ||
              options.backups > 0 ||
              options.timestamping ||
              options.directories ||
              options.links is Some(_) {
              @download.Replace(backups=options.backups)
            } else {
              @download.Unique
            },
            content_disposition=disposition,
            remove_on_error=false,
          ),
          path,
          None,
        )
      }
    }
  }
}

///|
priv struct DownloadProgress {
  mut output : @download.TransferOutput
  mut downloaded : Int64
  mut response_offset : Int64
}

///|
fn DownloadProgress::observe(
  self : DownloadProgress,
  event : @download.TransferEvent,
) -> Unit {
  match event {
    @download.OutputStarted(path~, response_offset~) => {
      self.response_offset = response_offset
      if path is Some(path) {
        // Retain the actual unique or Content-Disposition name across attempts.
        self.output = @download.FileOutput(
          path~,
          mode=@download.Append,
          content_disposition=false,
          remove_on_error=false,
        )
      }
    }
    @download.Progress(received~, ..) =>
      self.downloaded = self.downloaded.max(self.response_offset + received)
    _ => ()
  }
}

///|
async fn observe_transfer(
  log : LogDestination,
  interactive : Bool,
  label : String,
  event : @download.TransferEvent,
) -> Unit {
  match event {
    @download.Redirected(status~, to~, ..) =>
      log.write("Location: \{to} [following HTTP \{status}]\n")
    @download.ResponseStarted(status~, reason~, content_length~, ..) => {
      log.write("HTTP request sent, awaiting response... \{status} \{reason}\n")
      match content_length {
        Some(length) => log.write("Length: \{length}\nSaving to: '\{label}'\n")
        None => log.write("Length: unspecified\nSaving to: '\{label}'\n")
      }
    }
    @download.Progress(received~, content_length~) if interactive =>
      log.write(progress_text(label, received, content_length))
    @download.Completed(received~, ..) => {
      if interactive {
        log.write("\n")
      }
      log.write("'\{label}' saved [\{received}]\n")
    }
    _ => ()
  }
}

///|
async fn observe_probe(
  log : LogDestination,
  event : @download.TransferEvent,
) -> Unit {
  match event {
    @download.Redirected(status~, to~, ..) =>
      log.write("Location: \{to} [following HTTP \{status}]\n")
    @download.ResponseStarted(status~, reason~, content_length~, headers~, ..) => {
      log.write("HTTP request sent, awaiting response... \{status} \{reason}\n")
      if status >= 200 && status < 300 {
        let format = headers
          .iter()
          .find_first(field => field.name.to_lower() == "content-type")
          .map(field => {
            " [" +
            field.value.split(";").next().unwrap().trim().to_owned() +
            "]"
          })
          .unwrap_or("")
        let length = content_length
          .map(n => n.to_string())
          .unwrap_or("unspecified")
        log.write("Length: " + length + format + "\n")
      }
    }
    _ => ()
  }
}

///|
fn progress_text(
  label : String,
  received : Int64,
  content_length : Int64?,
) -> String {
  let detail = match content_length {
    Some(total) if total > 0L => {
      let percent = (received.to_double() * 100.0 / total.to_double())
        .clamp(min=0.0, max=100.0)
        .to_int()
      "\{percent}% [\{received}/\{total}]"
    }
    _ => "\{received} bytes"
  }
  "\r\{label} \{detail}\u{1b}[K"
}

///|
async fn download_one(
  options : Options,
  log : LogDestination,
  url : String,
  jar : @download.CookieJar?,
  basic_hosts~ : Map[String, Bool] = Map([]),
  lookup_env~ : (String) -> String? = @env.get_env_var,
  completed? : async (@download.TransferResult) -> Unit,
) -> Int32 {
  let mut discover_name = !options.spider &&
    options.continue_download &&
    options.content_disposition &&
    options.output_document is None &&
    options.request_method == @netops.Get
  let (output, initial_label, resume_from) = output_for(
    options,
    url,
    defer_resume=discover_name,
  ) catch {
    err => {
      log.write("wget: \{err}\n")
      return 3
    }
  }
  if options.no_clobber &&
    output is @download.FileOutput(path~, content_disposition=false, ..) &&
    !options.adjust &&
    !options.trust_names &&
    options.output_document is None &&
    @fs.exists(path) {
    log.write("File '" + path + "' already there; not retrieving.\n")
    return 0
  }
  let mut label = initial_label
  let headers = options.headers.copy()
  if options.user_agent != "" && !@netops.has_header(headers, "User-Agent") {
    headers.push(@netops.http_header("User-Agent", options.user_agent))
  }
  if options.referer is Some(value) && !@netops.has_header(headers, "Referer") {
    headers.push(@netops.http_header("Referer", value))
  }
  if !headers.any(header => header.name.to_lower() == "accept") {
    headers.push(@netops.http_header("Accept", "*/*"))
  }
  let conditional = if !options.spider &&
    options.timestamping &&
    options.if_modified &&
    options.output_document is None {
    timestamp_header(label)
  } else {
    None
  }
  if conditional is Some(header) {
    headers.push(header)
  }
  let interactive = !options.quiet &&
    options.log_file is None &&
    @platform.terminal_output_enabled(@platform.IfTerminal, @platform.Stderr)
  let progress : DownloadProgress = {
    output,
    downloaded: resume_from.unwrap_or(0L),
    response_offset: 0L,
  }
  let started = @async.now()
  let mut probe_head = options.spider
  let mut attempt = 0
  for ;; {
    attempt += 1
    if probe_head && options.verbose {
      log.write("Spider mode enabled. Check if remote file exists.\n")
    }
    if options.verbose {
      log.write("--  \{url}\n")
    }
    let proxy_url = proxy_for(
      url,
      options.no_proxy,
      options.utf8_hosts,
      lookup_env~,
    )
    try {
      let mut request_options = @download.options(
        utf8_hosts=options.utf8_hosts,
        decode_iri=options.decode_iri,
        ca_file?=options.ca_file,
        protocol?=options.protocol,
        compressed=options.compressed,
        limit_rate=options.limit_rate,
        start_pos?=match options.start_pos {
          Some(start) if progress.downloaded == 0L => Some(start)
          _ => None
        },
        save_headers=options.save_headers,
        server_response=options.server_response,
        adjust_extension=options.adjust && options.output_document is None,
        trust_server_names=options.trust_names &&
          options.output_document is None,
        request_method=if probe_head {
          @netops.Head
        } else {
          options.request_method
        },
        headers~,
        body=if probe_head { @netops.EmptyBody } else { options.body },
        redirects=@download.FollowRedirects(options.max_redirects),
        verify_tls=!options.no_check_certificate,
        proxy_url?,
        connect_timeout_ms=options.connect_timeout_ms,
        idle_timeout_ms=options.read_timeout_ms,
        fail_on_http_error=true,
        content_on_error=options.content_on_error,
        ignore_length=options.ignore_length,
        http_error_statuses=if conditional is Some(_) { [] } else { [304] },
        resume_from?=if progress.downloaded > 0L {
          Some(progress.downloaded)
        } else {
          None
        },
        keep_output_on_not_modified=conditional is Some(_),
        cookie_jar?=jar,
        basic_user?=options.user,
        basic_password?=options.password,
        basic_preemptive=options.auth_no_challenge,
        basic_challenged_hosts=basic_hosts,
      )
      if discover_name {
        let discovery = @download.transfer(url, @download.DiscardOutput, {
          ..request_options,
          request_method: @netops.Head,
          body: @netops.EmptyBody,
          resume_from: None,
        })
        let selected = discovery.content_disposition_filename()
        let (selected_output, selected_label, selected_resume) = output_for(
          options,
          url,
          selected_name?=selected,
        ) catch {
          error => {
            log.write("wget: \{error}\n")
            return 3
          }
        }
        progress.output = selected_output
        progress.downloaded = selected_resume.unwrap_or(0L)
        progress.response_offset = 0L
        label = selected_label
        request_options = { ..request_options, resume_from: selected_resume, }
        discover_name = false
      }
      let response = @download.transfer(url, progress.output, request_options, observer=event => {
        if event is @download.ResponseHeader(raw) {
          let line = @utf8.decode_lossy(raw).trim_end(chars="\r\n")
          if !line.is_empty() {
            log.write("  " + line.to_owned() + "\n")
          }
        } else if options.spider {
          observe_probe(log, event)
        } else {
          progress.observe(event)
          if options.verbose {
            observe_transfer(
              log,
              interactive && options.progress != Some(false),
              label,
              event,
            )
          }
          if options.progress == Some(true) &&
            (options.quiet || !interactive || !options.verbose) &&
            event is @download.Completed(received~, content_length~) {
            let speed = received * 1000L / (@async.now() - started).max(1L)
            let units = if options.report_bits {
              (speed * 8L).to_string() + " b/s"
            } else {
              speed.to_string() + " B/s"
            }
            let bar = if options.progress_dot {
              "."
            } else {
              progress_text(label, received, content_length)
            }
            @stdio.stderr.write(bar + " " + units + "\n")
          }
        }
      })
      if completed is Some(done) {
        done(response)
      }
      if !options.verbose && !options.spider {
        log.write(
          "URL:" +
          url +
          " [" +
          response.received.to_string() +
          "] -> \"" +
          label +
          "\"\n",
        )
      }
      if options.spider {
        let content_type = response.headers
          .iter()
          .find_first(field => field.name.to_lower() == "content-type")
          .map(field => {
            field.value.split(";").next().unwrap().trim().to_lower().to_owned()
          })
        log.write(
          if content_type
            is (None | Some("text/html" | "application/xhtml+xml" | "text/css")) {
            "Remote file exists and could contain further links,\nbut recursion is disabled -- not retrieving.\n\n"
          } else {
            "Remote file exists.\n\n"
          },
        )
      }
    } catch {
      @netops.TransferError(kind~, message~, status~, ..) => {
        if probe_head && status is Some(500 | 501) {
          if options.tries != 0 && attempt >= options.tries {
            return 4
          }
          probe_head = false
          if options.retry_delay_ms > 0 {
            @async.sleep(options.retry_delay_ms)
          }
          continue
        }
        if options.spider && kind == @netops.HttpStatusFailure {
          log.write("Remote file does not exist -- broken link!!!\n\n")
          return 8
        }
        let retryable = can_retry(options, kind, status, message)
        if retryable &&
          options.start_pos is None &&
          (!options.compressed || progress.downloaded == 0L) &&
          !(options.body is @netops.StdinBody) &&
          (options.tries == 0 || attempt < options.tries) {
          log.write("wget: \{message}; retrying\n")
          if options.retry_delay_ms > 0 {
            @async.sleep(options.retry_delay_ms)
          }
          continue
        }
        log.write("wget: \{message}\n")
        if retryable && kind == @netops.HttpStatusFailure {
          return 4
        }
        return exit_code(kind)
      }
      err => {
        log.write("wget: \{err}\n")
        return 1
      }
    } noraise {
      _ => return 0
    }
  }
}

///|
async fn run(
  options : Options,
  lookup_env~ : (String) -> String? = @env.get_env_var,
) -> Int32 {
  if options.version {
    @stdio.stdout.write("wget \{MODULE_VERSION}\n")
    return 0
  }
  if options.help {
    @stdio.stdout.write(metadata_help())
    return 0
  }
  let log = open_log(options) catch {
    err => {
      @stdio.stderr.write("wget: cannot open log file: \{err}\n")
      return 3
    }
  }
  defer log.close()
  let urls = options.urls.copy()
  for input in options.input_files {
    let values = read_url_file(input, options) catch {
      err => {
        log.write("wget: cannot read input file '\{input}': \{err}\n")
        return 3
      }
    }
    urls.append(values)
  }
  if urls.is_empty() {
    log.write("wget: missing URL\nUsage: wget [OPTION]... [URL]...\n")
    return 1
  }
  if options.timestamping && options.output_document is Some(_) {
    log.write(
      "WARNING: timestamping does nothing in combination with -O. See the manual\nfor details.\n\n",
    )
    options.timestamping = false
  }
  if options.continue_download && options.start_pos is Some(_) {
    @stdio.stderr.write(
      "Specifying both --start-pos and --continue is not recommended; --continue will be disabled.\n",
    )
    options.continue_download = false
  }
  if options.links is Some(_) &&
    (
      options.output_document is Some(_) ||
      !(options.body is @netops.EmptyBody) ||
      options.spider
    ) {
    log.write("wget: recursive downloads require individual GET output files\n")
    return 1
  }
  if options.output_document is Some(path) && path != "-" {
    if options.no_clobber && @fs.exists(path) {
      return 1
    }
    let file = @fs.open(
      path,
      mode=WriteOnly,
      create_mode=if options.continue_download {
        OpenOrCreate
      } else {
        CreateOrTruncate
      },
    ) catch {
      err => {
        log.write("\{path}: \{err}\n")
        return 3
      }
    }
    file.close()
  }
  let jar = if options.cookies {
    Some(@download.CookieJar::new())
  } else {
    None
  }
  if jar is Some(jar) && options.load_cookies is Some(path) {
    jar.load(path) catch {
      err => log.write("wget: cannot read cookie jar '\{path}': \{err}\n")
    }
  }
  let mut result = 0
  let basic_hosts : Map[String, Bool] = Map([])
  let seen : Set[String] = Set([])
  let queue = urls.map(url => (url, url, 0))
  let files : Map[String, String] = Map([])
  let pages : Map[String, String] = Map([])
  let mut total = 0L
  for index = 0; index < queue.length(); index = index + 1 {
    if options.quota > 0L && total >= options.quota {
      break
    }
    let (url, root, depth) = queue[index]
    if options.links is Some(_) {
      if seen.contains(url) {
        continue
      }
      seen.insert(url)
    }
    if index > 0 && options.wait_ms > 0 {
      let delay = if options.random_wait && @env.rand(1) is Some(bytes) {
        (options.wait_ms.to_double() *
        (0.5 + bytes[0].to_int().to_double() / 256.0))
        .min(2147483647.0)
        .to_int()
      } else {
        options.wait_ms
      }
      @async.sleep(delay)
    }
    let status = download_one(
      options,
      log,
      url,
      jar,
      basic_hosts~,
      lookup_env~,
      completed=response => {
        total += response.received
        guard response.output_path is Some(path) &&
          response.status >= 200 &&
          response.status < 300 &&
          response.status != 204 else {
          return
        }
        let html = response.headers.any(field => {
          field.name.to_lower() == "content-type" &&
          field.value.to_lower().has_prefix("text/html")
        })
        if options.convert is Some(_) &&
          !options.delete_after &&
          options.output_document is None {
          files[url] = path
          files[response.effective_url] = path
          if html {
            pages[path] = response.effective_url
          } else {
            pages.remove(path)
          }
        }
        if options.links is Some(policy) &&
          (depth < policy.depth || policy.requisites) &&
          html {
          let text = @utf8.decode_lossy(@fs.read_file(path).binary())
          let start = @netops.parse_absolute_url(root)
          for
            link in html_links(
              text,
              Some(response.effective_url),
              Some(policy),
              depth,
            ) {
            guard link.target is Some(link) else { continue }
            let parsed = @netops.parse_absolute_url(link)
            if !seen.contains(link) && policy.allows(start, parsed) {
              if parsed.origin_key() != start.origin_key() &&
                (
                  options.user is Some(_) ||
                  options.password is Some(_) ||
                  !options.headers.is_empty()
                ) {
                continue
              }
              queue.push((link, root, depth + 1))
            }
          }
        }
        if options.delete_after && options.output_document is None {
          @fs.remove(path)
        }
      },
    )
    if status != 0 && (result == 0 || status < result) {
      result = status
    }
  }
  if options.convert is Some(conversion) {
    for path, url in pages {
      conversion.rewrite(path, url, files) catch {
        error => {
          log.write(
            "wget: cannot convert links in '" +
            path +
            "': " +
            error.to_string() +
            "\n",
          )
          if result == 0 || result > 3 {
            result = 3
          }
        }
      }
    }
  }
  if jar is Some(jar) && options.save_cookies is Some(path) {
    jar.save(path, include_session=options.keep_session_cookies) catch {
      err => log.write("wget: cannot write cookie jar '\{path}': \{err}\n")
    }
  }
  result
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args is ["--version" | "-V"] {
    @stdio.stdout.write("wget \{MODULE_VERSION}\n")
    return
  }
  if metadata_args is ["--help" | "-h"] {
    @stdio.stdout.write(metadata_help())
    return
  }
  let options = parse_options(configured_arguments(@env.args()[1:])) catch {
    ShowUsage => {
      @stdio.stderr.write(
        "Usage: wget [OPTION]... [URL]...\n\nTry `wget --help' for more options.\n",
      )
      @env.exit(2)
      return
    }
    InvocationError(message) => {
      @stdio.stderr.write(message + "\n")
      @env.exit(1)
      return
    }
    UsageError(message) => {
      @stdio.stderr.write("wget: \{message}\n")
      @env.exit(2)
      return
    }
    ConfigError(status, message) => {
      @stdio.stderr.write("wget: " + message + "\n")
      @env.exit(status)
      return
    }
    error => {
      @stdio.stderr.write("wget: " + error.to_string() + "\n")
      @env.exit(2)
      return
    }
  }
  let status = run(options)
  if status != 0 {
    @env.exit(status)
  }
}
