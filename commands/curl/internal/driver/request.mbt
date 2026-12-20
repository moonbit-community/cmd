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
  let names = if url.length() >= 8 &&
    url[:8].equal_ignore_ascii_case("https://") {
    ["https_proxy", "HTTPS_PROXY", "ALL_PROXY", "all_proxy"]
  } else {
    ["http_proxy", "ALL_PROXY", "all_proxy"]
  }
  for name in names {
    if @env.get_env_var(name) is Some(value) {
      return Some(value)
    }
  }
  None
}

///|
fn request_options(
  options : Options,
  url : String,
  body : @netops.RequestBody,
  jar : @download.CookieJar?,
  offset : Int64,
) -> @download.Options {
  let headers : Array[@netops.HttpHeader] = []
  if options.compressed &&
    !@netops.has_header(options.headers, "accept-encoding") &&
    !options.suppressed_headers.contains("accept-encoding") {
    headers.push(@netops.http_header("Accept-Encoding", "deflate, gzip"))
  }
  if options.user_agent != Some("") &&
    !@netops.has_header(options.headers, "user-agent") &&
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
  if !@netops.has_header(headers, "accept") &&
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
    !@netops.has_header(headers, "content-type") &&
    !options.suppressed_headers.contains("content-type") {
    headers.push(@netops.http_header("Content-Type", "application/json"))
  }
  let (basic_user, basic_password) = match options.user {
    Some(value) =>
      match value.split_once(":") {
        Some((user, password)) =>
          (Some(user.to_owned()), Some(password.to_owned()))
        None => (Some(value), None)
      }
    None => (None, None)
  }
  @download.options(
    utf8_hosts=utf8_hosts(),
    path_as_is=options.path_as_is,
    show_headers=options.show_headers,
    head_response=options.head,
    request_method=request_method(options, body),
    http_version=options.http_version,
    ca_file?=options.ca_file,
    keepalive?=options.keepalive,
    destinations=options.destinations,
    protocol?=options.protocol,
    raw=options.raw,
    compressed=options.compressed,
    unbuffered=options.unbuffered,
    limit_rate=options.limit_rate,
    request_target?=options.target,
    redirect_protocols?=options.redirect_schemes,
    disallow_user=options.disallow_user,
    resume_from?=if offset > 0L { Some(offset) } else { None },
    strict_resume=true,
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
    preserve_method_on_redirect=!options.follow &&
      options.request_method is Some(_),
    keep_post=options.keep_post,
    referer?=options.referer,
    auto_referer=options.auto_referer,
    verify_tls=!options.insecure,
    proxy_url?=proxy_for(options, url),
    connect_timeout_ms=options.connect_timeout_ms,
    idle_timeout_ms=if options.low_time > 0 && options.low_speed > 0L {
      options.idle_timeout_ms.min(options.low_time)
    } else {
      options.idle_timeout_ms
    },
    max_time_ms?=options.max_time_ms,
    max_file_size=options.max_file_size,
    ignore_content_length=options.ignore_content_length,
    fail_on_http_error=options.fail is DropBody,
    cookie_jar?=jar,
    cookie_data?,
    basic_user?,
    basic_password?,
  )
}
