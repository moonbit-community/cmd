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
  let (seconds, _) = @fs.mtime(path) catch {
    @os_error.OSError(_) as error if error.is_ENOENT() => return None
    error => raise error
  }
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
      let size = if options.continue_download && !defer_resume {
        Some(@fs.file_size(path)) catch {
          @os_error.OSError(_) as error if error.is_ENOENT() => None
          error => raise error
        }
      } else {
        None
      }
      let mode : @download.TransferFileMode = if size is Some(_) {
        Append
      } else if options.no_clobber {
        Exclusive
      } else if options.unlink ||
        options.backups > 0 ||
        options.timestamping ||
        options.directories ||
        options.links is Some(_) {
        Replace(backups=options.backups)
      } else {
        Unique
      }
      (
        @download.FileOutput(
          path~,
          mode~,
          content_disposition=disposition,
          remove_on_error=false,
        ),
        path,
        size,
      )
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
priv enum RequestPhase {
  Probe
  DiscoverName
  Transfer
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
  let mut phase = if options.spider {
    Probe
  } else if options.continue_download &&
    options.content_disposition &&
    options.output_document is None &&
    options.request_method == @netops.Get {
    DiscoverName
  } else {
    Transfer
  }
  let (output, initial_label, resume_from) = output_for(
    options,
    url,
    defer_resume=phase is DiscoverName,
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
  if !@netops.has_header(headers, "Accept") {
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
  let mut attempt = 0
  for ;; {
    attempt += 1
    if phase is Probe && options.verbose {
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
        request_method=if phase is Probe {
          @netops.Head
        } else {
          options.request_method
        },
        headers~,
        body=if phase is Probe { @netops.EmptyBody } else { options.body },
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
      if phase is DiscoverName {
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
        phase = Transfer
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
        let remaining = options.tries == 0 || attempt < options.tries
        if phase is Probe && status is Some(500 | 501) {
          guard remaining else { return 4 }
          phase = Transfer
        } else {
          if options.spider && kind == @netops.HttpStatusFailure {
            log.write("Remote file does not exist -- broken link!!!\n\n")
            return 8
          }
          let retryable = can_retry(options, kind, status, message)
          guard retryable &&
            remaining &&
            options.start_pos is None &&
            (!options.compressed || progress.downloaded == 0L) &&
            !(options.body is @netops.StdinBody) else {
            log.write("wget: \{message}\n")
            if retryable && kind == @netops.HttpStatusFailure {
              return 4
            }
            return exit_code(kind)
          }
          log.write("wget: \{message}; retrying\n")
        }
        if options.retry_delay_ms > 0 {
          @async.sleep(options.retry_delay_ms)
        }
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
