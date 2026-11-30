///|
fn validate_options(options : Options) -> Unit raise TransferError {
  if options.connect_timeout_ms <= 0 || options.idle_timeout_ms <= 0 {
    raise transfer_error(TimeoutFailure, "timeouts must be greater than zero")
  }
  if options.max_time_ms is Some(value) && value <= 0 {
    raise transfer_error(
      TimeoutFailure,
      "maximum transfer time must be greater than zero",
    )
  }
  if options.resume_from is Some(offset) && offset < 0L {
    raise transfer_error(ProtocolFailure, "resume offset must not be negative")
  }
  match options.redirects {
    FollowRedirects(limit) if limit < 0 =>
      raise transfer_error(
        RedirectFailure,
        "redirect limit must not be negative",
      )
    _ => ()
  }
}

///|
fn request_headers(
  parsed : ParsedUrl,
  headers : ArrayView[HttpHeader],
  length : Int64?,
  resume_from : Int64?,
  credentials~ : String?,
  suppressed~ : Array[String] = [],
) -> Array[HttpHeader] {
  let fields = headers.to_owned()
  if !@netops.has_header(fields, "Authorization") &&
    !suppressed.contains("authorization") {
    if credentials is Some(value) {
      fields.insert(
        0,
        @netops.http_header(
          "Authorization",
          "Basic " + @base64.encode(@utf8.encode(value)),
        ),
      )
    } else if parsed.user_info is Some(user_info) {
      fields.push(
        @netops.http_header(
          "Authorization",
          "Basic " +
          @base64.encode(@utf8.encode(@netops.percent_decode(user_info))),
        ),
      )
    }
  }
  if length is Some(value) &&
    !@netops.has_header(fields, "Content-Length") &&
    !suppressed.contains("content-length") {
    fields.push(@netops.http_header("Content-Length", value.to_string()))
  }
  if !@netops.has_header(fields, "Accept-Encoding") &&
    !suppressed.contains("accept-encoding") {
    // Keep transfer counts and Range offsets on the encoded representation.
    fields.push(@netops.http_header("Accept-Encoding", "identity"))
  }
  if resume_from is Some(value) &&
    value > 0L &&
    !@netops.has_header(fields, "Range") &&
    !suppressed.contains("range") {
    fields.push(@netops.http_header("Range", "bytes=\{value}-"))
  }
  fields
}
