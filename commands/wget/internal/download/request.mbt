///|
fn validate_options(options : Options) -> Unit raise TransferError {
  if options.connect_timeout_ms <= 0 || options.idle_timeout_ms <= 0 {
    raise transfer_error(TimeoutFailure, "timeouts must be greater than zero")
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
priv struct PreparedHeaders {
  persistent : Array[HttpHeader]
  per_request : Array[HttpHeader]
  authorization_supplied : Bool
}

///|
fn set_header(
  fields : Array[HttpHeader],
  name : String,
  value : String,
) -> Unit {
  let lower = name.to_lower()
  for index in 0..<fields.length() {
    if fields[index].name.to_lower() == lower {
      fields[index] = @netops.http_header(fields[index].name, value)
      return
    }
  }
  fields.push(@netops.http_header(name, value))
}

///|
fn request_headers(
  headers : ArrayView[HttpHeader],
  length : Int64?,
  resume_from : Int64?,
) -> PreparedHeaders {
  let persistent : Array[HttpHeader] = []
  let per_request : Array[HttpHeader] = []
  for header in headers {
    if header.name.to_lower() == "user-agent" {
      set_header(persistent, header.name, header.value)
    } else {
      set_header(per_request, header.name, header.value)
    }
  }
  let authorization_supplied = @netops.has_header(per_request, "Authorization")
  if length is Some(value) && !@netops.has_header(per_request, "Content-Length") {
    per_request.push(@netops.http_header("Content-Length", value.to_string()))
  }
  if !@netops.has_header(per_request, "Accept-Encoding") {
    // Keep transfer counts and Range offsets on the encoded representation.
    per_request.push(@netops.http_header("Accept-Encoding", "identity"))
  }
  if resume_from is Some(value) &&
    value > 0L &&
    !@netops.has_header(per_request, "Range") {
    per_request.push(@netops.http_header("Range", "bytes=\{value}-"))
  }
  { persistent, per_request, authorization_supplied, }
}
