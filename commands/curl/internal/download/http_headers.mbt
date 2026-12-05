///|
priv struct HeaderBlock {
  mut code : Int32
  mut pending : Bytes?
  mut length : Int64?
}

///|
fn HeaderBlock::admit_length(
  self : HeaderBlock,
  value : String,
  maximum : Int64,
) -> Unit raise TransferError {
  let malformed = transfer_error(
    @netops.MalformedReplyFailure,
    "Invalid Content-Length: value",
  )
  for item in value.split(",") {
    let part = item.trim(chars=" \t")
    let mut end = 0
    while end < part.length() && part[end] is ('0'..<='9') {
      end += 1
    }
    guard end > 0 else { raise malformed }
    let length = @string.parse_int64(part[:end]) catch {
      _ => {
        if maximum != 0L {
          raise transfer_error(FileSizeFailure, "Maximum file size exceeded")
        }
        // curl leaves the last representable length in effect on overflow.
        return
      }
    }
    guard end == part.length() &&
      (self.length is None || self.length == Some(length)) else {
      raise malformed
    }
    self.length = Some(length)
  }
}

///|
async fn HeaderBlock::admit_header(
  self : HeaderBlock,
  raw : Bytes,
  field~ : Bool,
  url : ParsedUrl,
  options : Options,
  on_line : async (Bytes, HttpHeader?) -> Unit,
) -> HttpHeader? {
  let mut end = raw.length()
  if end > 0 && raw[end - 1] == b'\n' {
    end -= 1
  }
  if end > 0 && raw[end - 1] == b'\r' {
    end -= 1
  }
  let bytes = raw[:end].to_owned()
  guard !bytes.to_array().contains(b'\x00') else {
    raise transfer_error(@netops.MalformedReplyFailure, "Nul byte in header")
  }
  guard !bytes.to_array().contains(b'\r') else {
    raise transfer_error(
      @netops.MalformedReplyFailure,
      "Carriage return found in header",
    )
  }
  let admitted = if field {
    guard @netops.parse_header_line(bytes) is Some(field) else {
      raise transfer_error(
        @netops.MalformedReplyFailure,
        "Header without colon",
      )
    }
    let name = field.name.to_lower()
    if name == "content-length" &&
      !options.ignore_content_length &&
      self.code >= 200 &&
      !(self.code is (204 | 304)) {
      self.admit_length(field.value, options.max_file_size)
    }
    if name == "set-cookie" && options.cookie_jar is Some(jar) {
      if parse_cookie_octets(cookie_text(field.bytes())) is Some(cookie) {
        jar.receive(url, [cookie], @fsops.current_timestamp().seconds)
      }
    }
    Some(field)
  } else {
    None
  }
  on_line(raw, admitted)
  admitted
}

///|
async fn HeaderBlock::receive(
  self : HeaderBlock,
  event : @netops.ResponseLine,
  url : ParsedUrl,
  options : Options,
  on_line : async (Bytes, HttpHeader?) -> Unit,
) -> HttpHeader? {
  if event is Status(code, bytes) {
    if bytes.is_empty() || bytes[bytes.length() - 1] != b'\n' {
      raise transfer_error(@netops.EmptyReplyFailure, "Empty reply from server")
    }
    self.code = code
    self.length = None
  }
  let raw = match event {
    Status(_, bytes) | Field(bytes) | End(bytes) => bytes
    Eof => {
      // Curl's transfer cleanup exposes a buffered tail without parsing it.
      if self.pending is Some(previous) {
        on_line(previous, None)
      }
      self.pending = None
      return None
    }
  }
  if event is Field(_) &&
    raw.length() > 0 &&
    (raw[0] == b' ' || raw[0] == b'\t') {
    if self.pending is Some(previous) {
      let left = cookie_text(previous).trim_end(chars="\r\n \t")
      let right = cookie_text(raw).trim_start(chars=" \t")
      self.pending = Some(
        cookie_bytes(left.to_owned() + " " + right.to_owned()),
      )
      return None
    }
  }
  let admitted = match self.pending {
    Some(previous) =>
      self.admit_header(previous, field=true, url, options, on_line)
    None => None
  }
  self.pending = None
  match event {
    Field(_) => self.pending = Some(raw)
    _ => ignore(self.admit_header(raw, field=false, url, options, on_line))
  }
  admitted
}
