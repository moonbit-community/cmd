///|
using @netops {
  type HttpMethod,
  type HttpHeader,
  type RequestBody,
  type TransferError,
  type ParsedUrl,
  transfer_error,
  failure_context,
  with_failure_context,
  response_body_failure,
  has_basic_challenge,
  uses_basic_authentication,
  invalid_url,
}

///|
#derive(Eq, Debug)
pub(all) enum RedirectPolicy {
  NoRedirects
  FollowRedirects(Int32)
}

///|
#derive(Eq, Debug)
pub(all) enum TransferFileMode {
  Truncate
  Clobber
  Numbered
  Append
}

///|
#derive(Debug)
pub(all) enum TransferOutput {
  StandardOutput
  DiscardOutput
  FileOutput(
    path~ : String,
    mode~ : TransferFileMode,
    content_disposition~ : Bool,
    remove_on_error~ : Bool,
  )
}

///|
pub(all) struct Options {
  ca_file : String?
  keepalive : @netops.KeepAlive?
  destinations : Array[Destination]
  protocol : @netops.IpProtocolPreference?
  raw : Bool
  compressed : Bool
  limit_rate : Int64
  unbuffered : Bool
  request_target : String?
  redirect_protocols : Set[String]?
  disallow_user : Bool
  strict_resume : Bool
  utf8_hosts : Bool
  path_as_is : Bool
  show_headers : Bool
  head_response : Bool?
  request_method : HttpMethod
  http_version : @netops.HttpVersion
  headers : Array[HttpHeader]
  suppressed_headers : Array[String]
  body : RequestBody
  redirects : RedirectPolicy
  preserve_method_on_redirect : Bool
  keep_post : Array[Int32]
  referer : String?
  auto_referer : Bool
  verify_tls : Bool
  proxy_url : String?
  connect_timeout_ms : Int32
  idle_timeout_ms : Int32
  max_time_ms : Int32?
  max_file_size : Int64
  ignore_content_length : Bool
  fail_on_http_error : Bool
  range : ByteRange?
  resume_from : Int64?
  cookie_jar : CookieJar?
  cookie_data : String?
  basic_user : String?
  basic_password : String?
}

///|
pub fn options(
  ca_file? : String,
  keepalive? : @netops.KeepAlive,
  destinations~ : Array[Destination] = [],
  protocol? : @netops.IpProtocolPreference,
  raw~ : Bool = false,
  compressed~ : Bool = false,
  limit_rate~ : Int64 = 0L,
  unbuffered~ : Bool = false,
  request_target? : String,
  redirect_protocols? : Set[String],
  disallow_user~ : Bool = false,
  strict_resume~ : Bool = false,
  utf8_hosts~ : Bool = true,
  path_as_is~ : Bool = false,
  show_headers~ : Bool = false,
  head_response? : Bool,
  request_method~ : HttpMethod = Get,
  http_version~ : @netops.HttpVersion = Http11,
  headers~ : Array[HttpHeader] = [],
  suppressed_headers~ : Array[String] = [],
  body~ : RequestBody = EmptyBody,
  redirects~ : RedirectPolicy = NoRedirects,
  preserve_method_on_redirect~ : Bool = false,
  keep_post~ : Array[Int32] = [],
  referer? : String,
  auto_referer~ : Bool = false,
  verify_tls~ : Bool = true,
  proxy_url? : String,
  connect_timeout_ms~ : Int32 = 30_000,
  idle_timeout_ms~ : Int32 = 30_000,
  max_time_ms? : Int32,
  max_file_size~ : Int64 = 0L,
  ignore_content_length~ : Bool = false,
  fail_on_http_error~ : Bool = false,
  range? : ByteRange,
  resume_from? : Int64,
  cookie_jar? : CookieJar,
  cookie_data? : String,
  basic_user? : String,
  basic_password? : String,
) -> Options {
  {
    ca_file,
    keepalive,
    destinations,
    protocol,
    raw,
    compressed,
    limit_rate,
    unbuffered,
    request_target,
    redirect_protocols,
    disallow_user,
    strict_resume,
    utf8_hosts,
    path_as_is,
    show_headers,
    head_response,
    request_method,
    http_version,
    headers,
    suppressed_headers,
    body,
    redirects,
    preserve_method_on_redirect,
    keep_post,
    referer,
    auto_referer,
    verify_tls,
    proxy_url,
    connect_timeout_ms,
    idle_timeout_ms,
    max_time_ms,
    max_file_size,
    ignore_content_length,
    fail_on_http_error,
    range,
    resume_from,
    cookie_jar,
    cookie_data,
    basic_user,
    basic_password,
  }
}

///|
#derive(Debug)
pub(all) enum TransferEvent {
  ResponseHeader(Bytes, status~ : Int32)
  ResponseStarted(
    url~ : String,
    status~ : Int32,
    reason~ : String,
    headers~ : Array[HttpHeader],
    content_length~ : Int64?,
  )
  Redirected(status~ : Int32, from~ : String, to~ : String)
  OutputStarted(path~ : String?, response_offset~ : Int64)
  OutputWarning(String)
  Progress(received~ : Int64, content_length~ : Int64?)
  Completed(received~ : Int64, content_length~ : Int64?)
}

///|
pub(all) struct TransferResult {
  requested_url : String
  effective_url : String
  status : Int32
  reason : String
  headers : Array[HttpHeader]
  received : Int64
  output_path : String?
  redirects : Int32
}

///|
pub extend RedirectPolicy with Eq::{not_equal, equal}

///|
pub extend RedirectPolicy with @debug.Debug::{to_repr}

///|
pub extend TransferFileMode with Eq::{not_equal, equal}

///|
pub extend TransferFileMode with @debug.Debug::{to_repr}

///|
pub extend TransferOutput with @debug.Debug::{to_repr}

///|
pub extend TransferEvent with @debug.Debug::{to_repr}
