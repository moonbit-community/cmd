///|
/// Split an HTTP field without interpreting its value octets. A caller owns
/// admission of non-framing metadata; the transport validates framing later.
pub fn parse_header_line(line : Bytes) -> HttpHeader? {
  guard line.find(b":") is Some(colon) else { return None }
  let name = @utf8.decode_lossy(line[:colon])
  let mut start = colon + 1
  let mut end = line.length()
  while start < end && (line[start] == b' ' || line[start] == b'\t') {
    start += 1
  }
  while end > start && (line[end - 1] == b' ' || line[end - 1] == b'\t') {
    end -= 1
  }
  Some(http_header_bytes(name, line[start:end].to_owned()))
}

///|
pub fn validate_headers(
  headers : ArrayView[HttpHeader],
) -> Unit raise TransferError {
  for header in headers {
    ignore(header.validated_field())
  }
}

///|
fn HttpHeader::validated_field(
  self : HttpHeader,
) -> (String, Bytes) raise TransferError {
  let bytes = self.bytes()
  if !wire_token(self.name) ||
    (self.octets is None && self.value.contains("\r")) ||
    bytes.find(b"\n") is Some(_) ||
    self.value != @utf8.decode_lossy(bytes) {
    raise transfer_error(ProtocolFailure, "invalid HTTP header '\{self.name}'")
  }
  let name = self.name.to_lower()
  if name is ("host" | "transfer-encoding") {
    raise transfer_error(
      ProtocolFailure,
      "HTTP header '\{self.name}' is managed by the transport",
    )
  }
  (name, bytes)
}

///|
async fn open_request_file(path : String) -> @fs.File {
  @fs.open(path, mode=ReadOnly) catch {
    error =>
      raise transfer_error(
        InputFailure,
        "cannot open request body '\{path}': \{error}",
      )
  }
}

///|
pub async fn RequestBody::length(body : RequestBody) -> Int64? {
  match body {
    EmptyBody => None
    BytesBody(data) => Some(data.length().to_int64())
    FileBody(path) => {
      let file = open_request_file(path)
      defer file.close()
      Some(file.size()) catch {
        err =>
          raise transfer_error(
            InputFailure,
            "cannot determine request body size '\{path}': \{err}",
          )
      }
    }
    StdinBody => None
  }
}

///|
pub fn uses_basic_authentication(value : String) -> Bool {
  let value = value.to_lower().trim_start()
  value == "basic" || value.has_prefix("basic ") || value.has_prefix("basic\t")
}

///|
pub fn has_basic_challenge(value : String) -> Bool {
  let mut part = StringBuilder()
  let mut quoted = false
  let mut escaped = false
  for character in value {
    if quoted {
      part.write_char(character)
      if escaped {
        escaped = false
      } else if character == '\\' {
        escaped = true
      } else if character == '"' {
        quoted = false
      }
    } else if character == ',' {
      if basic_challenge_part(part.to_string()) {
        return true
      }
      part = StringBuilder()
    } else {
      part.write_char(character)
      if character == '"' {
        quoted = true
      }
    }
  }
  !quoted && basic_challenge_part(part.to_string())
}

///|
fn basic_challenge_part(value : String) -> Bool {
  let value = value.trim().to_owned()
  uses_basic_authentication(value) && !value[5:].trim_start().has_prefix("=")
}

///|
/// Test for a field name without merging duplicate request fields.
pub fn has_header(fields : ArrayView[HttpHeader], name : String) -> Bool {
  let name = name.to_lower()
  fields.any(field => field.name.to_lower() == name)
}
