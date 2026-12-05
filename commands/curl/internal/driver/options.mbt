///|
priv enum HttpFailure {
  Allow
  DropBody
  KeepBody
}

///|
fn http_failure(parsed : @cli.ParsedArgs) -> HttpFailure {
  match
    parsed.last_occurrence([
      "fail", "no-fail", "fail-with-body", "no-fail-with-body",
    ]) {
    Some("fail") => DropBody
    Some("fail-with-body") => KeepBody
    _ => Allow
  }
}

///|
priv struct Options {
  urls : Array[String]
  mut url_count : Int32
  urls_from_file : Set[Int32]
  outputs : Array[OutputName]
  uploads : Array[String]
  mut output_dir : String?
  mut file_mode : @download.TransferFileMode
  mut create_dirs : Bool
  mut skip_existing : Bool
  mut remote_header_name : Bool
  mut silent : Bool
  mut show_error : Bool
  mut fail : HttpFailure
  mut progress_meter : Bool
  keep_post : Array[Int32]
  mut referer : String?
  mut auto_referer : Bool
  mut fail_early : Bool
  mut get : Bool
  mut version : Bool
  mut user_agent : String?
  mut location : Bool
  mut max_redirects : Int32
  mut head : Bool
  mut show_headers : Bool
  mut dump_header : String?
  mut etag_compare : String?
  mut etag_save : String?
  mut request_method : @netops.HttpMethod?
  mut http_version : @netops.HttpVersion
  mut path_as_is : Bool
  headers : Array[@netops.HttpHeader]
  suppressed_headers : Array[String]
  mut body : @netops.RequestBody
  mut query : String?
  mut range : @download.ByteRange?
  mut json : Bool
  mut retry_count : Int32
  mut retry_delay_ms : Int32
  mut retry_max_time_ms : Int32?
  mut retry_connection_refused : Bool
  mut retry_all_errors : Bool
  mut connect_timeout_ms : Int32
  mut max_time_ms : Int32?
  mut max_file_size : Int64
  mut ignore_content_length : Bool
  mut idle_timeout_ms : Int32
  mut insecure : Bool
  mut proxy_url : String?
  mut no_proxy : String?
  mut remove_on_error : Bool
  mut help : Bool
  mut user : String?
  cookies : Array[String]
  mut cookie_jar : String?
}

///|
priv suberror UsageError {
  UsageError(String)
  MethodConflict(String, String, quiet~ : Bool)
}

///|
const GET_OPTION = "GET (-G, --get)"

///|
const HEAD_OPTION = "HEAD (-I, --head)"

///|
const POST_OPTION = "POST (-d, --data)"

///|
const PUT_OPTION = "PUT (-T, --upload-file)"

///|
fn parse_nonnegative(value : String, option : String) -> Int32 raise UsageError {
  let result = @string.parse_int(value) catch {
    _ => raise UsageError("\{option}: expected a non-negative integer")
  }
  if result < 0 {
    raise UsageError("\{option}: expected a non-negative integer")
  }
  result
}

///|
fn parse_redirect_limit(value : String) -> Int32 raise UsageError {
  let result = @string.parse_int(value) catch {
    _ => raise UsageError("--max-redirs: expected -1 or a non-negative integer")
  }
  if result < -1 {
    raise UsageError("--max-redirs: expected -1 or a non-negative integer")
  }
  result
}

///|
fn parse_seconds(value : String, option : String) -> Int32 raise UsageError {
  @cli.parse_idle_timeout(value) catch {
    _ => raise UsageError("\{option}: expected a positive number of seconds")
  }
}

///|
fn parse_seconds_or_zero(
  value : String,
  option : String,
) -> Int32 raise UsageError {
  let seconds = @string.parse_double(value) catch {
    _ =>
      raise UsageError("\{option}: expected a non-negative number of seconds")
  }
  if seconds == 0.0 {
    return 0
  }
  if seconds < 0.0 {
    raise UsageError("\{option}: expected a non-negative number of seconds")
  }
  parse_seconds(value, option)
}

///|
fn parse_retry_seconds(
  value : String,
  option : String,
) -> Int32 raise UsageError {
  let seconds = @string.parse_int(value) catch {
    _ =>
      raise UsageError(
        "\{option}: expected a non-negative integer number of seconds",
      )
  }
  if seconds < 0 || seconds > 2_147_483 {
    raise UsageError("\{option}: seconds exceed the supported timer range")
  }
  seconds * 1000
}

///|
fn parse_header(
  value : String,
  raw~ : Bool = false,
) -> @netops.HttpHeader raise UsageError {
  if !value.contains(":") && value.has_suffix(";") && value.length() > 1 {
    return @netops.http_header(value[:value.length() - 1].to_owned(), "")
  }
  guard value.find(":") is Some(index) && index > 0 else {
    raise UsageError("--header: invalid header '\{value}'")
  }
  let name = value[:index].to_owned().trim().to_owned()
  let content = value[index + 1:].trim(chars=" \t").to_owned()
  if raw {
    @netops.http_header_bytes(name, @utf8.encode(content))
  } else {
    @netops.http_header(name, content)
  }
}

///|
fn default_options() -> Options {
  {
    urls: [],
    url_count: 0,
    urls_from_file: Set([]),
    outputs: [],
    uploads: [],
    output_dir: None,
    file_mode: @download.Truncate,
    create_dirs: false,
    skip_existing: false,
    remote_header_name: DEFAULT_REMOTE_HEADER_NAME,
    silent: DEFAULT_SILENT,
    show_error: DEFAULT_SHOW_ERROR,
    fail: if DEFAULT_FAIL {
      DropBody
    } else {
      Allow
    },
    progress_meter: true,
    keep_post: [],
    referer: None,
    auto_referer: false,
    fail_early: false,
    get: false,
    version: false,
    user_agent: None,
    location: DEFAULT_LOCATION,
    max_redirects: DEFAULT_MAX_REDIRECTS,
    head: DEFAULT_HEAD,
    show_headers: DEFAULT_HEAD,
    dump_header: None,
    etag_compare: None,
    etag_save: None,
    request_method: None,
    http_version: Http11,
    path_as_is: false,
    headers: [],
    suppressed_headers: [],
    body: @netops.EmptyBody,
    query: None,
    range: None,
    json: false,
    retry_count: DEFAULT_RETRY_COUNT,
    retry_delay_ms: DEFAULT_RETRY_DELAY_MS,
    retry_max_time_ms: None,
    retry_connection_refused: DEFAULT_RETRY_CONNECTION_REFUSED,
    retry_all_errors: DEFAULT_RETRY_ALL_ERRORS,
    connect_timeout_ms: DEFAULT_CONNECT_TIMEOUT_MS,
    max_time_ms: None,
    max_file_size: 0L,
    ignore_content_length: false,
    idle_timeout_ms: DEFAULT_IDLE_TIMEOUT_MS,
    insecure: DEFAULT_INSECURE,
    proxy_url: None,
    no_proxy: None,
    remove_on_error: DEFAULT_REMOVE_ON_ERROR,
    help: false,
    user: None,
    cookies: [],
    cookie_jar: None,
  }
}

///|
fn option_specs() -> Array[@cli.OptionSpec] {
  let specs = transfer_option_specs()
  specs.append(negative_option_specs())
  specs
}

///|
fn enabled(parsed : @cli.ParsedArgs, name : String) -> Bool {
  parsed.last_occurrence([name, "no-" + name]) == Some(name)
}

///|
fn parse_options(
  args : ArrayView[String],
  file_headers~ : Set[Int32] = Set([]),
  data~ : RequestData = RequestData::new(),
  options~ : Options = default_options(),
) -> Options raise UsageError {
  let parsed = @cli.parse(args, option_specs()) catch {
    @cli.CliError(option~, message~, ..) =>
      raise UsageError("\{message}: '\{option}'")
  }
  for raw in parsed.values("max-filesize") {
    match parse_file_size(raw) {
      Ok(size) => options.max_file_size = size
      Err(reason) => raise UsageError("--max-filesize: " + reason)
    }
  }
  options.urls.append(parsed.operands)
  options.urls.append(parsed.values("url"))
  options.outputs.append(
    transfer_outputs(parsed, from_list=options.urls_from_file),
  )
  options.uploads.append(parsed.values("upload-file"))
  options.output_dir = parsed.last_value("output-dir")
  options.file_mode = match parsed.last_occurrence(["clobber", "no-clobber"]) {
    Some("clobber") => @download.Clobber
    Some("no-clobber") => @download.Numbered
    _ => @download.Truncate
  }
  options.create_dirs = enabled(parsed, "create-dirs")
  options.skip_existing = enabled(parsed, "skip-existing")
  options.ignore_content_length = enabled(parsed, "ignore-content-length")
  options.remote_header_name = enabled(parsed, "remote-header-name")
  options.silent = enabled(parsed, "silent")
  options.show_error = enabled(parsed, "show-error")
  options.fail = http_failure(parsed)
  options.progress_meter = parsed.last_occurrence([
      "progress-meter", "no-progress-meter",
    ]) !=
    Some("no-progress-meter")
  for code in [301, 302, 303] {
    if enabled(parsed, "post" + code.to_string()) {
      options.keep_post.push(code)
    }
  }
  if parsed.last_value("referer") is Some(value) {
    let initial = if value.strip_suffix(";auto") is Some(prefix) {
      options.auto_referer = true
      prefix
    } else {
      value[:]
    }
    if !initial.is_empty() {
      options.referer = Some(initial.to_owned())
    }
  }
  options.fail_early = enabled(parsed, "fail-early")
  options.get = enabled(parsed, "get")
  options.version = parsed.contains("version")
  options.user_agent = parsed.last_value("user-agent")
  options.location = enabled(parsed, "location")
  options.path_as_is = enabled(parsed, "path-as-is")
  if parsed.last_occurrence(["http1.0", "http1.1"]) == Some("http1.0") {
    options.http_version = Http10
  }
  options.head = enabled(parsed, "head")
  options.show_headers = parsed.last_occurrence([
      "head", "no-head", "include", "show-headers", "no-show-headers", "no-include",
    ])
    is Some("head" | "include" | "show-headers")
  options.dump_header = parsed.last_value("dump-header")
  options.etag_compare = parsed.last_value("etag-compare")
  options.etag_save = parsed.last_value("etag-save")
  options.retry_connection_refused = enabled(parsed, "retry-connrefused")
  options.retry_all_errors = enabled(parsed, "retry-all-errors")
  options.insecure = enabled(parsed, "insecure")
  options.remove_on_error = enabled(parsed, "remove-on-error")
  options.help = parsed.contains("help")
  options.user = parsed.last_value("user")
  if options.user is Some(user) && !user.contains(":") {
    raise UsageError(
      "--user requires user:password; interactive password entry is unavailable",
    )
  }
  options.cookies.append(parsed.values("cookie"))
  options.cookie_jar = parsed.last_value("cookie-jar")
  if parsed.last_value("max-redirs") is Some(value) {
    options.max_redirects = parse_redirect_limit(value)
  }
  for index, value in parsed.values("header") {
    let header = parse_header(value, raw=file_headers.contains(index))
    if value.contains(":") &&
      header.value == "" &&
      !["host", "transfer-encoding"].contains(header.name.to_lower()) {
      options.suppressed_headers.push(header.name.to_lower())
    } else {
      options.headers.push(header)
    }
  }
  if parsed.last_value("request") is Some(value) {
    options.request_method = Some(
      @netops.parse_http_method(value) catch {
        _ => raise UsageError("--request: unsupported HTTP method '\{value}'")
      },
    )
  }
  options.range = data.range
  options.json = parsed.contains("json")
  options.query = data.query.map(buffer => {
    query_text(buffer.to_bytes()) catch {
      _ =>
        raise UsageError(
          "--url-query: raw query contains non-UTF-8 bytes; use an encoded field",
        )
    }
  })
  if data.post is Some(buffer) {
    options.body = @netops.BytesBody(buffer.to_bytes())
  }
  if parsed.last_value("retry") is Some(value) {
    options.retry_count = parse_nonnegative(value, "--retry")
  }
  if parsed.last_value("retry-delay") is Some(value) {
    options.retry_delay_ms = parse_retry_seconds(value, "--retry-delay")
  }
  if parsed.last_value("retry-max-time") is Some(value) {
    let timeout = parse_retry_seconds(value, "--retry-max-time")
    options.retry_max_time_ms = if timeout == 0 { None } else { Some(timeout) }
  }
  if parsed.last_value("connect-timeout") is Some(value) {
    let timeout = parse_seconds_or_zero(value, "--connect-timeout")
    options.connect_timeout_ms = if timeout == 0 {
      DEFAULT_CONNECT_TIMEOUT_MS
    } else {
      timeout
    }
  }
  if parsed.last_value("max-time") is Some(value) {
    let timeout = parse_seconds_or_zero(value, "--max-time")
    options.max_time_ms = if timeout == 0 { None } else { Some(timeout) }
  }
  if parsed.last_value("idle-timeout") is Some(value) {
    options.idle_timeout_ms = parse_seconds(value, "--idle-timeout")
  }
  options.proxy_url = parsed.last_value("proxy")
  options.no_proxy = parsed.last_value("noproxy")
  if !options.version && !options.help {
    let mut selected = match parsed.last_occurrence(["head", "no-head"]) {
      Some("head") => Some(HEAD_OPTION)
      Some(_) => Some(GET_OPTION)
      None => None
    }
    if parsed.order.any(is_post_option) {
      let requested = if !options.get {
        POST_OPTION
      } else if options.head {
        HEAD_OPTION
      } else {
        GET_OPTION
      }
      if selected is Some(previous) && previous != requested {
        raise MethodConflict(requested, previous, quiet=options.silent)
      }
      selected = Some(requested)
    }
    if options.uploads.any(path => !path.is_empty()) &&
      selected is Some(previous) {
      raise MethodConflict(PUT_OPTION, previous, quiet=options.silent)
    }
  }
  options
}
