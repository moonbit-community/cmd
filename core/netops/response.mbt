///|
/// Return comma-joined values of a response field. Set-Cookie remains separate in head().fields.
pub fn ResponseScope::header(self : ResponseScope, name : String) -> String? {
  self.headers.get(@http.CaseInsensitiveString(name))
}

///|
/// A bodyless response can still advertise the length of its representation.
pub fn ResponseScope::content_length(self : ResponseScope) -> Int64? {
  self.wire.content_length
}

///|
/// Describe an incomplete body when the command rejects the observed EOF boundary.
pub fn ResponseScope::incomplete_error(self : ResponseScope) -> TransferError {
  let received = self.received_bytes
  match self.head.framing {
    Chunked =>
      transfer_error(
        PartialBodyFailure,
        "chunked response body ended after \{received} bytes before its terminator",
      )
    FixedLength(expected) =>
      transfer_error(
        PartialBodyFailure,
        "response body ended after \{received} of \{expected} bytes",
      )
    Bodyless | CloseDelimited =>
      transfer_error(
        ReceiveFailure,
        "response body read failed: unexpected EOF",
      )
  }
}

///|
fn range_number(
  value : StringView,
  field : String,
) -> Int64 raise TransferError {
  wire_content_length(value) catch {
    _ => raise transfer_error(ProtocolFailure, "invalid resumed range " + field)
  }
}

///|
/// Validate a 206 range before a command appends any bytes to its output.
pub fn ResponseScope::resumed_range(
  self : ResponseScope,
  resume_from : Int64?,
) -> (Int64, Int64?) raise TransferError {
  guard resume_from is Some(offset) && offset > 0L && self.head.code == 206 else {
    return (0L, None)
  }
  guard self.header("Content-Range") is Some(value) &&
    value.split_once(" ") is Some((unit, range)) &&
    unit.to_lower() == "bytes" else {
    raise transfer_error(
      ProtocolFailure,
      "resumed response has no byte Content-Range",
    )
  }
  guard range.find("-") is Some(dash) &&
    range.find("/") is Some(slash) &&
    dash > 0 &&
    slash > dash + 1 else {
    raise transfer_error(ProtocolFailure, "invalid resumed Content-Range")
  }
  let start = range_number(range[:dash], "start")
  let end = range_number(range[dash + 1:slash], "end")
  guard start == offset && end >= start else {
    raise transfer_error(
      ProtocolFailure,
      "resumed response starts at the wrong offset",
    )
  }
  let total = range[slash + 1:]
  if total != "*" {
    let total = range_number(total, "length")
    guard total > end else {
      raise transfer_error(
        ProtocolFailure,
        "resumed range exceeds the resource length",
      )
    }
  }
  let span = end - start + 1L
  if self.content_length() is Some(length) && length != span {
    raise transfer_error(
      ProtocolFailure,
      "resumed range and Content-Length disagree",
    )
  }
  (offset, Some(span))
}

///|
pub fn content_disposition_filename(value : String) -> String? {
  let mut regular : String? = None
  for part in value.split(";") {
    let item = part.trim().to_owned()
    let lower = item.to_lower()
    if lower.has_prefix("filename*=") {
      let raw = item[10:].trim().to_owned()
      let encoded = match raw.find("''") {
        Some(index) => raw[index + 2:].to_owned()
        None => raw
      }
      return Some(percent_decode(encoded))
    }
    if lower.has_prefix("filename=") {
      let raw = item[9:].trim().to_owned()
      regular = Some(
        if raw.length() >= 2 && raw.has_prefix("\"") && raw.has_suffix("\"") {
          raw[1:raw.length() - 1].to_owned()
        } else {
          raw
        },
      )
    }
  }
  regular
}
