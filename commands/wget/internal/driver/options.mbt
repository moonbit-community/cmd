///|
priv struct Options {
  mut ca_file : String?
  mut filename_os : FilenameOS
  mut filename_case : FilenameCase
  mut ascii_names : Bool
  mut escape_controls : Bool
  mut progress_dot : Bool
  mut report_bits : Bool
  mut version : Bool
  mut protocol : @netops.IpProtocolPreference?
  mut compressed : Bool
  mut start_pos : Int64?
  mut limit_rate : Int64
  mut quota : Int64
  mut wait_ms : Int32
  mut random_wait : Bool
  mut prefix : String?
  mut directories : Bool
  mut hosts : Bool
  mut protocol_dirs : Bool
  mut cut : Int32
  mut page : String
  mut no_clobber : Bool
  mut adjust : Bool
  mut trust_names : Bool
  mut save_headers : Bool
  mut server_response : Bool
  mut verbose : Bool
  mut progress : Bool?
  mut delete_after : Bool
  mut if_modified : Bool
  mut retry_host : Bool
  mut backups : Int32
  mut unlink : Bool
  mut base : String?
  mut html_input : Bool
  mut links : LinkPolicy?
  mut convert : LinkConversion?
  urls : Array[String]
  input_files : Array[String]
  mut help : Bool
  mut quiet : Bool
  mut user_agent : String
  mut referer : String?
  mut spider : Bool
  mut output_document : String?
  mut log_file : String?
  mut append_log : Bool
  mut continue_download : Bool
  mut timestamping : Bool
  mut tries : Int32
  mut retry_connection_refused : Bool
  retry_http_statuses : Array[Int32]
  mut retry_delay_ms : Int32
  mut max_redirects : Int32
  mut content_disposition : Bool
  mut content_on_error : Bool
  mut ignore_length : Bool
  headers : Array[@netops.HttpHeader]
  mut request_method : @netops.HttpMethod
  mut body : @netops.RequestBody
  mut no_check_certificate : Bool
  mut no_proxy : Bool
  mut utf8_hosts : Bool
  mut decode_iri : Bool
  mut connect_timeout_ms : Int32
  mut read_timeout_ms : Int32
  mut user : String?
  mut password : String?
  mut auth_no_challenge : Bool
  mut cookies : Bool
  mut load_cookies : String?
  mut save_cookies : String?
  mut keep_session_cookies : Bool
}

///|
priv suberror UsageError {
  UsageError(String)
}

///|
fn default_options() -> Options {
  {
    ca_file: None,
    filename_os: if @async.platform is Windows {
      Windows
    } else {
      Unix
    },
    filename_case: Preserve,
    ascii_names: false,
    escape_controls: true,
    progress_dot: false,
    report_bits: false,
    version: false,
    protocol: None,
    compressed: false,
    start_pos: None,
    limit_rate: 0L,
    quota: 0L,
    wait_ms: 0,
    random_wait: false,
    prefix: None,
    directories: false,
    hosts: true,
    protocol_dirs: false,
    cut: 0,
    page: "index.html",
    no_clobber: false,
    adjust: false,
    trust_names: false,
    save_headers: false,
    server_response: false,
    verbose: true,
    progress: None,
    delete_after: false,
    if_modified: true,
    retry_host: false,
    backups: 0,
    unlink: false,
    base: None,
    html_input: false,
    links: None,
    convert: None,
    urls: [],
    input_files: [],
    help: false,
    quiet: DEFAULT_QUIET,
    user_agent: "Wget/1.25.0",
    referer: None,
    spider: false,
    output_document: None,
    log_file: None,
    append_log: false,
    continue_download: DEFAULT_CONTINUE_DOWNLOAD,
    timestamping: DEFAULT_TIMESTAMPING,
    tries: DEFAULT_TRIES,
    retry_connection_refused: DEFAULT_RETRY_CONNECTION_REFUSED,
    retry_http_statuses: [],
    retry_delay_ms: DEFAULT_RETRY_DELAY_MS,
    max_redirects: DEFAULT_MAX_REDIRECTS,
    content_disposition: DEFAULT_CONTENT_DISPOSITION,
    content_on_error: false,
    ignore_length: false,
    headers: [],
    request_method: @netops.Get,
    body: @netops.EmptyBody,
    no_check_certificate: DEFAULT_NO_CHECK_CERTIFICATE,
    no_proxy: DEFAULT_NO_PROXY,
    utf8_hosts: false,
    decode_iri: true,
    connect_timeout_ms: DEFAULT_CONNECT_TIMEOUT_MS,
    read_timeout_ms: DEFAULT_READ_TIMEOUT_MS,
    user: None,
    password: None,
    auth_no_challenge: DEFAULT_AUTH_NO_CHALLENGE,
    cookies: DEFAULT_COOKIES,
    load_cookies: None,
    save_cookies: None,
    keep_session_cookies: DEFAULT_KEEP_SESSION_COOKIES,
  }
}

///|
fn parse_nonnegative(value : String, option : String) -> Int32 raise UsageError {
  let result = @string.parse_int(value) catch {
    _ => raise UsageError("\{option}: invalid number '\{value}'")
  }
  if result < 0 {
    raise UsageError("\{option}: invalid number '\{value}'")
  }
  result
}

///|
fn parse_seconds(value : String, option : String) -> Int32 raise UsageError {
  @args.parse_idle_timeout(value) catch {
    _ => raise UsageError("\{option}: invalid time period '\{value}'")
  }
}

///|
fn retry_interval(
  value : String,
  option~ : String = "--waitretry",
) -> Int32 raise UsageError {
  let (number, unit) = match value {
    [.. rest, 's'] => (rest, 1.0)
    [.. rest, 'm'] => (rest, 60.0)
    [.. rest, 'h'] => (rest, 3600.0)
    [.. rest, 'd'] => (rest, 86400.0)
    _ => (value[:], 1.0)
  }
  let magnitude = @string.parse_double(number) catch {
    _ => raise UsageError(option + ": Invalid time period '" + value + "'")
  }
  let seconds = magnitude * unit
  if seconds < 0.0 {
    raise UsageError(option + ": Negative time period '" + value + "'")
  }
  if seconds.is_nan() || seconds.is_inf() || seconds > 2147483.647 {
    raise UsageError(option + ": Invalid time period '" + value + "'")
  }
  (seconds * 1000.0).ceil().to_int()
}

///|
fn parse_header(value : String) -> @netops.HttpHeader raise UsageError {
  guard value.find(":") is Some(index) && index > 0 else {
    raise UsageError("--header: invalid header '\{value}'")
  }
  @netops.http_header(
    value[:index].to_owned().trim().to_owned(),
    value[index + 1:].to_owned().trim().to_owned(),
  )
}

///|
fn parse_statuses(value : String) -> Array[Int32] raise UsageError {
  let statuses : Array[Int32] = []
  for item in value.split(",") {
    let status = parse_nonnegative(
      item.trim().to_owned(),
      "--retry-on-http-error",
    )
    if status < 100 || status > 599 {
      raise UsageError("--retry-on-http-error: invalid HTTP status")
    }
    statuses.push(status)
  }
  statuses
}

///|
let option_specs : Array[@args.OptionSpec] = {
  let specs = transfer_option_specs()
  specs.append(restricted_option_specs())
  specs.append(negative_option_specs())
  specs.append(enabled_option_specs())
  specs
}

///|
fn enabled(parsed : @args.ParsedArgs, name : String) -> Bool {
  parsed.last_occurrence([name, "no-" + name]) == Some(name)
}

///|
fn boolean_value(name : String, value : String) -> Bool raise UsageError {
  match value.to_lower() {
    "on" | "yes" | "1" => true
    "off" | "no" | "0" => false
    _ =>
      raise UsageError(
        name + ": Invalid boolean '" + value + "'; use `on' or `off'.",
      )
  }
}

///|
fn attached_boolean(name : String) -> Bool {
  name
  is ("--report-speed"
  | "--restrict-file-names"
  | "--backups"
  | "--ignore-length"
  | "--content-on-error"
  | "--auth-no-challenge")
}

///|
priv suberror InvocationError {
  InvocationError(String)
}

///|
fn parse_options(args : ArrayView[String]) -> Options raise {
  let parsed = @args.parse(args, option_specs) catch {
    CliError(kind=UnknownOption, option~, message~) =>
      raise UsageError(@args.with_help_hint("wget", "\{message}: '\{option}'"))
    CliError(option~, message~, ..) =>
      raise UsageError("\{message}: '\{option}'")
  }
  for spec in restricted_option_specs() {
    if parsed.contains(spec.name) && enabled(parsed, spec.name) {
      raise UsageError(
        "--" + spec.name + ": unavailable in this transfer profile",
      )
    }
  }
  let options = default_options()
  options.version = parsed.contains("version")
  options.ca_file = parsed.last_value("ca-certificate")
  if parsed.last_value("remote-encoding") is Some(value) &&
    !["utf8", "utf-8", "ascii", "us-ascii"].contains(value.to_lower()) {
    raise UsageError("--remote-encoding: expected UTF-8 or ASCII")
  }
  for value in parsed.values("restrict-file-names") {
    let mut rest = value[:]
    for ;; {
      let (rule, tail) = rest.split_once(",").unwrap_or((rest, ""[:]))
      match rule {
        "unix" => options.filename_os = Unix
        "windows" => options.filename_os = Windows
        "vms" => options.filename_os = Vms
        "lowercase" => options.filename_case = Lower
        "uppercase" => options.filename_case = Upper
        "nocontrol" => options.escape_controls = false
        "ascii" => options.ascii_names = true
        _ =>
          raise UsageError(
            "--restrict-file-names: Invalid restriction '\{rest}',\n    use [unix|vms|windows],[lowercase|uppercase],[nocontrol],[ascii].",
          )
      }
      if tail.is_empty() {
        break
      }
      rest = tail
    }
  }
  if parsed.last_value("progress") is Some(value) {
    options.progress_dot = match value.split(":").next().unwrap() {
      "dot" => true
      "bar" => false
      _ => raise UsageError("--progress: expected dot or bar")
    }
  }
  if parsed.contains("report-speed") {
    options.report_bits = match parsed.last_value("report-speed") {
      Some("bits") => true
      Some("bytes") => false
      _ => raise UsageError("--report-speed: expected bits or bytes")
    }
  }
  options.prefix = parsed.last_value("directory-prefix")
  options.page = parsed.last_value("default-page").unwrap_or("index.html")
  if !@download.safe_component(options.page) {
    raise UsageError("--default-page: invalid file name")
  }
  options.cut = parse_nonnegative(
    parsed.last_value("cut-dirs").unwrap_or("0"),
    "--cut-dirs",
  )
  options.base = parsed.last_value("base")
  options.html_input = enabled(parsed, "force-html")
  options.links = link_policy(parsed)
  if enabled(parsed, "convert-links") || enabled(parsed, "convert-file-only") {
    options.convert = Some({
      file_only: enabled(parsed, "convert-file-only"),
      backup: enabled(parsed, "backup-converted"),
    })
  }
  options.directories = match
    parsed.last_occurrence([
      "directories", "force-directories", "no-directories", "no-force-directories",
    ]) {
    Some("directories" | "force-directories") => true
    Some(_) => false
    None => options.links is Some(_)
  }
  options.hosts = parsed.last_occurrence([
      "host-directories", "no-host-directories",
    ]) !=
    Some("no-host-directories")
  options.protocol_dirs = enabled(parsed, "protocol-directories")
  options.no_clobber = parsed.last_occurrence(["clobber", "no-clobber"]) ==
    Some("no-clobber")
  options.adjust = enabled(parsed, "adjust-extension")
  options.trust_names = enabled(parsed, "trust-server-names")
  options.delete_after = enabled(parsed, "delete-after")
  options.unlink = enabled(parsed, "unlink")
  if parsed.last_occurrence(["backups", "no-backups"]) == Some("backups") {
    options.backups = parse_nonnegative(
      parsed.last_value("backups").unwrap_or("1"),
      "--backups",
    )
  }
  options.retry_host = enabled(parsed, "retry-on-host-error")
  options.server_response = enabled(parsed, "server-response") ||
    enabled(parsed, "debug")
  options.save_headers = enabled(parsed, "save-headers")
  options.verbose = parsed.last_occurrence(["verbose", "no-verbose"]) !=
    Some("no-verbose")
  options.if_modified = parsed.last_occurrence([
      "if-modified-since", "no-if-modified-since",
    ]) !=
    Some("no-if-modified-since")
  options.progress = parsed
    .last_occurrence(["show-progress", "no-show-progress"])
    .map(s => s == "show-progress")
  options.random_wait = enabled(parsed, "random-wait")
  if parsed.last_value("wait") is Some(value) {
    options.wait_ms = retry_interval(value, option="--wait")
  }
  if parsed.last_value("limit-rate") is Some(value) {
    options.limit_rate = byte_count(value, "--limit-rate")
  }
  if parsed.last_value("quota") is Some(value) {
    options.quota = byte_count(value, "--quota")
  }
  if parsed.last_value("start-pos") is Some(value) {
    options.start_pos = Some(byte_count(value, "--start-pos"))
  }
  if enabled(parsed, "inet4-only") && enabled(parsed, "inet6-only") {
    raise UsageError("--inet4-only and --inet6-only are mutually exclusive")
  }
  options.protocol = if enabled(parsed, "inet4-only") {
    Some(OnlyV4)
  } else if enabled(parsed, "inet6-only") {
    Some(OnlyV6)
  } else {
    match parsed.last_value("prefer-family").map(value => value.to_lower()) {
      Some("ipv4") => Some(FavorV4)
      Some("ipv6") => Some(FavorV6)
      None | Some("none") => None
      _ => raise UsageError("--prefer-family: expected IPv4, IPv6 or none")
    }
  }
  if parsed.last_occurrence(["cache", "no-cache"]) == Some("no-cache") {
    options.headers.push(@netops.http_header("Cache-Control", "no-cache"))
    options.headers.push(@netops.http_header("Pragma", "no-cache"))
  }
  if parsed.last_occurrence(["http-keep-alive", "no-http-keep-alive"]) ==
    Some("no-http-keep-alive") {
    options.headers.push(@netops.http_header("Connection", "Close"))
  }
  options.urls.append(parsed.operands)
  options.input_files.append(parsed.values("input-file"))
  options.help = parsed.contains("help")
  options.quiet = enabled(parsed, "quiet")
  options.user_agent = parsed
    .last_value("user-agent")
    .unwrap_or(options.user_agent)
  options.referer = parsed.last_value("referer")
  options.spider = enabled(parsed, "spider")
  options.output_document = parsed.last_value("output-document")
  options.continue_download = enabled(parsed, "continue")
  options.timestamping = enabled(parsed, "timestamping") ||
    enabled(parsed, "mirror")
  let usage = "\nUsage: wget [OPTION]... [URL]..."
  if options.quiet && enabled(parsed, "verbose") {
    raise InvocationError(
      "Can't be verbose and quiet at the same time." + usage,
    )
  }
  if options.no_clobber && options.timestamping {
    raise InvocationError(
      "Can't timestamp and not clobber old files at the same time." + usage,
    )
  }
  let partial = options.start_pos is Some(_) || options.continue_download
  options.compressed = match parsed.last_value("compression") {
    None | Some("none") => false
    Some("auto") => !partial
    Some("gzip") if !partial => true
    Some("gzip") =>
      raise UsageError(
        "--compression=gzip cannot be combined with partial downloads",
      )
    _ => raise UsageError("--compression: expected auto, gzip or none")
  }
  if options.compressed {
    options.headers.push(@netops.http_header("Accept-Encoding", "gzip"))
  }
  options.retry_connection_refused = enabled(parsed, "retry-connrefused")
  options.content_disposition = enabled(parsed, "content-disposition")
  let positive_index : Map[String, Int32] = Map([])
  for name in parsed.order {
    match name {
      "no-auth-no-challenge" => options.auth_no_challenge = false
      "no-content-on-error" => options.content_on_error = false
      "no-ignore-length" => options.ignore_length = false
      "content-on-error" | "ignore-length" | "auth-no-challenge" => {
        let index = positive_index.get(name).unwrap_or(0)
        positive_index[name] = index + 1
        let value = match parsed.occurrences[name][index] {
          Some(text) => boolean_value("--" + name, text)
          None => true
        }
        match name {
          "content-on-error" => options.content_on_error = value
          "ignore-length" => options.ignore_length = value
          _ => options.auth_no_challenge = value
        }
      }
      _ => ()
    }
  }
  options.no_check_certificate = parsed.last_occurrence([
      "check-certificate", "no-check-certificate",
    ]) ==
    Some("no-check-certificate")
  options.no_proxy = parsed.last_occurrence(["proxy", "no-proxy"]) ==
    Some("no-proxy")
  if parsed.last_value("local-encoding") is Some(value) {
    options.utf8_hosts = match value.to_lower().replace_all(old="-", new="") {
      "utf8" => true
      "ascii" | "usascii" | "ansi_x3.41968" => false
      _ =>
        raise UsageError(
          "--local-encoding: unsupported encoding '" + value + "'",
        )
    }
  }
  options.decode_iri = !options.utf8_hosts &&
    parsed.last_occurrence(["iri", "no-iri"]) != Some("no-iri")
  if parsed.contains("iri") || parsed.contains("no-iri") {
    options.utf8_hosts = enabled(parsed, "iri")
  }
  options.user = match parsed.last_value("http-user") {
    Some(value) => Some(value)
    None => parsed.last_value("user")
  }
  options.password = match parsed.last_value("http-password") {
    Some(value) => Some(value)
    None => parsed.last_value("password")
  }
  options.cookies = parsed.last_occurrence(["cookies", "no-cookies"]) !=
    Some("no-cookies")
  options.load_cookies = parsed.last_value("load-cookies")
  options.save_cookies = parsed.last_value("save-cookies")
  options.keep_session_cookies = enabled(parsed, "keep-session-cookies")
  match parsed.last_occurrence(["output-file", "append-output"]) {
    Some("output-file") => {
      options.log_file = parsed.last_value("output-file")
      options.append_log = false
    }
    Some("append-output") => {
      options.log_file = parsed.last_value("append-output")
      options.append_log = true
    }
    _ => ()
  }
  if parsed.last_value("tries") is Some(value) {
    options.tries = parse_nonnegative(value, "--tries")
  }
  if parsed.last_value("waitretry") is Some(value) {
    options.retry_delay_ms = retry_interval(value)
  }
  if parsed.last_value("max-redirect") is Some(value) {
    options.max_redirects = parse_nonnegative(value, "--max-redirect")
  }
  for value in parsed.values("retry-on-http-error") {
    options.retry_http_statuses.append(parse_statuses(value))
  }
  for value in parsed.values("header") {
    if value == "" {
      options.headers.clear()
    } else {
      options.headers.push(parse_header(value))
    }
  }
  if parsed.last_value("method") is Some(value) {
    options.request_method = @netops.parse_http_method(value) catch {
      _ => raise UsageError("--method: unsupported HTTP method '\{value}'")
    }
  }
  let post = parsed.last_occurrence(["post-data", "post-file"])
  let body = parsed.last_occurrence(["body-data", "body-file"])
  if parsed.contains("post-data") && parsed.contains("post-file") {
    raise InvocationError(
      "You cannot specify both --post-data and --post-file.",
    )
  }
  if post is Some(_) && parsed.contains("method") {
    raise InvocationError(
      "You cannot use --post-data or --post-file along with --method. --method expects data through --body-data and --body-file options",
    )
  }
  if body is Some(_) && !parsed.contains("method") {
    raise InvocationError(
      "You must specify a method through --method=HTTPMethod to use with --body-data or --body-file.",
    )
  }
  if parsed.contains("body-data") && parsed.contains("body-file") {
    raise InvocationError(
      "You cannot specify both --body-data and --body-file.",
    )
  }
  if post is Some(_) {
    options.request_method = @netops.Post
    if !@netops.has_header(options.headers, "Content-Type") {
      options.headers.push(
        @netops.http_header("Content-Type", "application/x-www-form-urlencoded"),
      )
    }
  }
  let source = if post is Some(_) { post } else { body }
  if source is Some(name) {
    let value = parsed.last_value(name).unwrap()
    options.body = match name {
      "body-file" if value == "-" => @netops.StdinBody
      "body-file" | "post-file" => @netops.FileBody(value)
      _ => @netops.BytesBody(@utf8.encode(value))
    }
  }
  if parsed.last_occurrence(["timeout", "connect-timeout"]) is Some(name) {
    options.connect_timeout_ms = parse_seconds(
      parsed.last_value(name).unwrap(),
      "--" + name,
    )
  }
  match parsed.last_occurrence(["timeout", "read-timeout", "idle-timeout"]) {
    Some(name) => {
      let value = parsed.last_value(name).unwrap()
      options.read_timeout_ms = parse_seconds(value, "--" + name)
    }
    None => ()
  }
  options
}

///|
fn byte_count(value : String, option : String) -> Int64 raise UsageError {
  if value.to_lower() == "inf" && option == "--quota" {
    return 0L
  }
  let (number, scale) = match value {
    [.. n, 'k' | 'K'] => (n, 1024.0)
    [.. n, 'm' | 'M'] => (n, 1048576.0)
    [.. n, 'g' | 'G'] => (n, 1073741824.0)
    [.. n, 't' | 'T'] => (n, 1099511627776.0)
    _ => (value[:], 1.0)
  }
  let result = (@string.parse_double(number) catch { _ => -1.0 }) * scale
  guard result >= 0.0 && result < 9223372036854775808.0 else {
    raise UsageError(option + ": invalid byte count '" + value + "'")
  }
  result.to_int64()
}
