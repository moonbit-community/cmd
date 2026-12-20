///|
priv enum HttpFailure {
  Allow
  DropBody
  KeepBody
}

///|
fn http_failure(parsed : @args.ParsedArgs) -> HttpFailure {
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
priv struct GlobalOptions {
  mut parallel : Bool
  mut concurrency : Int32
  mut per_host : Int32
  mut silent : Bool
  mut show_error : Bool
  mut verbose : Bool
  mut fail_early : Bool
  mut progress_meter : Bool
  mut compact_progress : Bool
}

///|
fn GlobalOptions::new() -> GlobalOptions {
  {
    parallel: false,
    concurrency: 50,
    per_host: 0,
    silent: DEFAULT_SILENT,
    show_error: DEFAULT_SHOW_ERROR,
    verbose: false,
    fail_early: false,
    progress_meter: true,
    compact_progress: false,
  }
}

///|
fn GlobalOptions::report_errors(self : GlobalOptions) -> Bool {
  !self.silent || self.show_error
}

///|
fn GlobalOptions::set_flag(self : GlobalOptions, name : String) -> Unit {
  match name {
    "parallel" | "no-parallel" => self.parallel = name == "parallel"
    "silent" | "no-silent" => self.silent = name == "silent"
    "show-error" | "no-show-error" => self.show_error = name == "show-error"
    "verbose" | "no-verbose" => self.verbose = name == "verbose"
    "fail-early" | "no-fail-early" => self.fail_early = name == "fail-early"
    "progress-meter" | "no-progress-meter" =>
      self.progress_meter = name == "progress-meter"
    "progress-bar" | "no-progress-bar" =>
      self.compact_progress = name == "progress-bar"
    _ => ()
  }
}

///|
priv struct Options {
  global : GlobalOptions
  mut ca_file : String?
  mut keepalive : @netops.KeepAlive?
  destinations : Array[@download.Destination]
  mut interval : Int32
  mut write_out : String?
  mut raw : Bool
  mut compressed : Bool
  mut protocol : @netops.IpProtocolPreference?
  mut limit_rate : Int64
  mut low_speed : Int64
  mut low_time : Int32
  mut unbuffered : Bool
  mut junk_session : Bool
  mut resume_at : Resume?
  mut globoff : Bool
  mut follow : Bool
  mut disallow_user : Bool
  mut schemes : Set[String]?
  mut redirect_schemes : Set[String]?
  mut default_scheme : String?
  mut target : String?
  mut time_cond : String?
  forms : Array[(String, Bool)]
  mut form_escape : Bool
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
  mut fail : HttpFailure
  keep_post : Array[Int32]
  mut referer : String?
  mut auto_referer : Bool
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
  InvalidProtocol(String?)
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
  @args.parse_idle_timeout(value) catch {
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
fn default_options(global~ : GlobalOptions = GlobalOptions::new()) -> Options {
  {
    global,
    ca_file: None,
    keepalive: None,
    destinations: [],
    interval: 0,
    write_out: None,
    raw: false,
    compressed: false,
    protocol: None,
    limit_rate: 0L,
    low_speed: 0L,
    low_time: 0,
    unbuffered: false,
    junk_session: false,
    resume_at: None,
    globoff: false,
    follow: false,
    disallow_user: false,
    schemes: None,
    redirect_schemes: None,
    default_scheme: None,
    target: None,
    time_cond: None,
    forms: [],
    form_escape: false,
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
    fail: if DEFAULT_FAIL {
      DropBody
    } else {
      Allow
    },
    keep_post: [],
    referer: None,
    auto_referer: false,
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
let option_specs : Array[@args.OptionSpec] = {
  let specs = transfer_option_specs()
  specs.append(restricted_option_specs())
  specs.append(negative_option_specs())
  specs
}

///|
fn enabled(parsed : @args.ParsedArgs, name : String) -> Bool {
  parsed.last_occurrence([name, "no-" + name]) == Some(name)
}

///|
fn parse_options(
  args : ArrayView[String],
  file_headers~ : Set[Int32] = Set([]),
  data~ : RequestData = RequestData::new(),
  options~ : Options = default_options(),
) -> Options raise UsageError {
  let parsed = @args.parse(args, option_specs) catch {
    CliError(option~, message~, ..) =>
      raise UsageError("\{message}: '\{option}'")
  }
  for raw in parsed.values("max-filesize") {
    match parse_file_size(raw) {
      Ok(size) => options.max_file_size = size
      Err(reason) => raise UsageError("--max-filesize: " + reason)
    }
  }
  for spec in restricted_option_specs() {
    if parsed.contains(spec.name) && enabled(parsed, spec.name) {
      raise UsageError(
        "--" + spec.name + ": unavailable in this transfer profile",
      )
    }
  }
  options.ca_file = parsed.last_value("cacert")
  if parsed.last_occurrence(["keepalive", "no-keepalive"]) !=
    Some("no-keepalive") &&
    parsed.order.any(n => {
      n is ("keepalive" | "keepalive-cnt" | "keepalive-time")
    }) {
    options.keepalive = Some({
      seconds: parse_nonnegative(
        parsed.last_value("keepalive-time").unwrap_or("60"),
        "--keepalive-time",
      ),
      probes: parse_nonnegative(
        parsed.last_value("keepalive-cnt").unwrap_or("9"),
        "--keepalive-cnt",
      ),
    })
  }
  for name in ["connect-to", "resolve"] {
    for value in parsed.values(name) {
      options.destinations.push(
        @download.Destination::parse(value, resolve=name == "resolve") catch {
          _ => raise UsageError("--" + name + ": invalid connection mapping")
        },
      )
    }
  }
  for key in parsed.order {
    options.global.set_flag(key)
  }
  if parsed.last_value("parallel-max") is Some(value) {
    let count = parse_nonnegative(value, "--parallel-max")
    if count > 0 {
      options.global.concurrency = count.min(300)
    }
  }
  if parsed.last_value("parallel-max-host") is Some(value) {
    options.global.per_host = parse_nonnegative(value, "--parallel-max-host")
  }
  if parsed.last_value("rate") is Some(value) {
    let (number, unit) = value.split_once("/").unwrap_or((value[:], "h"[:]))
    let n = parse_nonnegative(number.to_owned(), "--rate")
    if n == 0 {
      raise UsageError("--rate: expected a positive number")
    }
    let period = match unit {
      "s" => 1000
      "m" => 60000
      "h" => 3600000
      "d" => 86400000
      _ => raise UsageError("--rate: expected s, m, h or d")
    }
    options.interval = period / n
  }
  options.write_out = parsed.last_value("write-out")
  options.raw = enabled(parsed, "raw")
  options.compressed = enabled(parsed, "compressed")
  options.unbuffered = parsed.last_occurrence(["buffer", "no-buffer"]) ==
    Some("no-buffer")
  options.junk_session = enabled(parsed, "junk-session-cookies")
  options.globoff = enabled(parsed, "globoff")
  options.follow = enabled(parsed, "follow")
  options.disallow_user = enabled(parsed, "disallow-username-in-url")
  options.default_scheme = parsed
    .last_value("proto-default")
    .map(s => s.to_lower())
  options.schemes = protocols(parsed.last_value("proto"))
  options.redirect_schemes = protocols(
    parsed.last_value("proto-redir"),
    redirect=true,
  )
  if options.schemes is Some(allowed) {
    let redirected = options.redirect_schemes.unwrap_or(allowed)
    options.redirect_schemes = Some(
      Set(redirected.iter().filter(s => allowed.contains(s)).to_array()),
    )
  }
  options.target = parsed.last_value("request-target")
  if options.target is Some(s) &&
    (s.is_empty() || s.iter().any(c => c <= ' ' || c == '\u007f')) {
    raise UsageError("--request-target: invalid request target")
  }
  options.time_cond = parsed.last_value("time-cond")
  options.protocol = match parsed.last_occurrence(["ipv4", "ipv6"]) {
    Some("ipv4") => Some(OnlyV4)
    Some(_) => Some(OnlyV6)
    None => None
  }
  if parsed.last_value("continue-at") is Some(value) {
    options.resume_at = Some(
      if value == "-" {
        Automatic
      } else {
        Offset(nonnegative_bytes(value, "--continue-at"))
      },
    )
    if parsed.order.any(n => {
        n
        is ("range"
        | "remove-on-error"
        | "no-clobber"
        | "remote-header-name"
        | "upload-file")
      }) {
      raise UsageError(
        "--continue-at: incompatible output, range or upload option",
      )
    }
  }
  if parsed.last_value("limit-rate") is Some(value) {
    options.limit_rate = match parse_file_size(value) {
      Ok(rate) => rate
      Err(message) => raise UsageError("--limit-rate: " + message)
    }
  }
  if parsed.last_value("speed-limit") is Some(value) {
    options.low_speed = nonnegative_bytes(value, "--speed-limit")
    options.low_time = 30000
  }
  if parsed.last_value("speed-time") is Some(value) {
    options.low_time = parse_retry_seconds(value, "--speed-time")
    if !parsed.contains("speed-limit") {
      options.low_speed = 1L
    }
  }
  options.form_escape = enabled(parsed, "form-escape")
  let files = parsed.values("form").iter()
  let literals = parsed.values("form-string").iter()
  for name in parsed.order {
    match name {
      "form" => options.forms.push((files.next().unwrap(), false))
      "form-string" => options.forms.push((literals.next().unwrap(), true))
      _ => ()
    }
  }
  if !options.forms.is_empty() &&
    parsed.order.any(n => is_post_option(n) || n is ("head" | "upload-file")) {
    raise UsageError("--form: incompatible request body option")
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
  options.fail = http_failure(parsed)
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
  options.get = enabled(parsed, "get")
  options.version = enabled(parsed, "version")
  options.user_agent = parsed.last_value("user-agent")
  options.location = enabled(parsed, "location") || options.follow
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
  options.help = parsed.contains("help") || enabled(parsed, "manual")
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
    let bytes = buffer.to_bytes()
    if enabled(parsed, "crlf") {
      let converted = @buffer.Buffer()
      for i, b in bytes {
        if b == b'\n' && (i == 0 || bytes[i - 1] != b'\r') {
          converted.write_byte(b'\r')
        }
        converted.write_byte(b)
      }
      options.body = @netops.BytesBody(converted.to_bytes())
    } else {
      options.body = @netops.BytesBody(bytes)
    }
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
        raise MethodConflict(requested, previous, quiet=options.global.silent)
      }
      selected = Some(requested)
    }
    if options.uploads.any(path => !path.is_empty()) &&
      selected is Some(previous) {
      raise MethodConflict(PUT_OPTION, previous, quiet=options.global.silent)
    }
  }
  options
}

///|
priv enum Resume {
  Automatic
  Offset(Int64)
}

///|
fn nonnegative_bytes(text : String, option : String) -> Int64 raise UsageError {
  let value = @string.parse_int64(text) catch { _ => -1L }
  guard value >= 0L else {
    raise UsageError(option + ": expected a non-negative integer")
  }
  value
}

///|
fn protocols(
  value : String?,
  redirect~ : Bool = false,
) -> Set[String]? raise UsageError {
  guard value is Some(value) else { return None }
  // A valid protocol list may exclude every transport implemented by this build.
  let all = [
    "dict", "file", "ftp", "ftps", "gopher", "gophers", "http", "https", "imap",
    "imaps", "ldap", "ldaps", "mqtt", "mqtts", "pop3", "pop3s", "rtsp", "smtp", "smtps",
    "telnet", "tftp", "ws", "wss",
  ]
  let allowed = if redirect {
    Set(["http", "https", "ftp", "ftps"])
  } else {
    Set(all)
  }
  for part in value.split(",") {
    if part.is_empty() {
      continue
    }
    let action = part[0]
    let name = if action is ('=' | '+' | '-') { part[1:] } else { part }
    let protocol = name.to_lower().to_owned()
    if protocol != "all" && !all.contains(protocol) {
      raise InvalidProtocol(Some(name.to_owned()))
    }
    if action == '=' {
      allowed.clear()
    }
    let schemes = if protocol == "all" { all } else { [protocol] }
    for scheme in schemes {
      if action == '-' {
        allowed.remove(scheme)
      } else {
        allowed.insert(scheme)
      }
    }
  }
  guard !allowed.is_empty() else { raise InvalidProtocol(None) }
  Some(allowed)
}
