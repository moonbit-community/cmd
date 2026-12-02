///|
/// Return comma-joined values of a response field. Set-Cookie remains separate in head().fields.
pub fn ResponseScope::header(self : ResponseScope, name : String) -> String? {
  self.headers.get(@http.CaseInsensitiveString(name))
}

///|
/// A bodyless response can still advertise the length of its representation.
pub fn ResponseScope::content_length(self : ResponseScope) -> Int64? {
  match self.head.framing {
    FixedLength(length) => Some(length)
    Chunked | CloseDelimited => None
    Bodyless => {
      if self.header("Transfer-Encoding") is Some(value) &&
        value.to_lower() == "chunked" {
        return None
      }
      guard self.header("Content-Length") is Some(value) else { return None }
      let length = @string.parse_int64(value) catch { _ => return None }
      if length >= 0L {
        Some(length)
      } else {
        None
      }
    }
  }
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
/// Validate a 206 range before a command appends any bytes to its output.
pub fn ResponseScope::resumed_range(
  self : ResponseScope,
  resume_from : Int64?,
) -> (Int64, Int64?) raise TransferError {
  guard resume_from is Some(offset) && offset > 0L && self.head.code == 206 else {
    return (0L, None)
  }
  guard self.header("Content-Range") is Some(value) &&
    value.has_prefix("bytes ") else {
    raise transfer_error(
      ProtocolFailure,
      "resumed response has no byte Content-Range",
    )
  }
  let range = value[6:]
  guard range.find("-") is Some(dash) &&
    range.find("/") is Some(slash) &&
    dash > 0 &&
    slash > dash + 1 else {
    raise transfer_error(ProtocolFailure, "invalid resumed Content-Range")
  }
  let start = @string.parse_int64(range[:dash]) catch {
    _ => raise transfer_error(ProtocolFailure, "invalid resumed range start")
  }
  let end = @string.parse_int64(range[dash + 1:slash]) catch {
    _ => raise transfer_error(ProtocolFailure, "invalid resumed range end")
  }
  guard start == offset && end >= start else {
    raise transfer_error(
      ProtocolFailure,
      "resumed response starts at the wrong offset",
    )
  }
  let total = range[slash + 1:]
  if total != "*" {
    let total = @string.parse_int64(total) catch {
      _ => raise transfer_error(ProtocolFailure, "invalid resumed range length")
    }
    guard total > end else {
      raise transfer_error(
        ProtocolFailure,
        "resumed range exceeds the resource length",
      )
    }
  }
  if self.content_length() is Some(length) && length != end - start + 1L {
    raise transfer_error(
      ProtocolFailure,
      "resumed range and Content-Length disagree",
    )
  }
  (offset, Some(end - start + 1L))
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
