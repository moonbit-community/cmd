///|
const MAX_RESPONSE_HEADER_BYTES = 1048576L

///|
const MAX_HTTP_LINE_BYTES = 65536

///|
const MAX_HTTP_FIELD_COUNT = 1024

///|
const MAX_INTERIM_RESPONSES = 128

///|
priv enum WireBody {
  Finished
  Fixed(Int64)
  UntilClose
  ChunkSize
  ChunkData(Int64)
  ChunkSeparator
  Trailers
}

///|
priv struct HttpWire {
  client : Connection
  mut closed : Bool
  chunks : @stream.ChunkReader
  mut pending : Bytes
  mut position : Int32
  mut body : WireBody
  mut content_length : Int64?
  mut header_bytes : Int64
  mut request_payload_bytes : Int64
}

///|
fn HttpWire::new(client : Connection, read_limit~ : Int32 = 65536) -> HttpWire {
  {
    client,
    closed: false,
    chunks: @stream.ChunkReader::new(client.reader(), size=read_limit),
    pending: b"",
    position: 0,
    body: Finished,
    content_length: None,
    header_bytes: 0L,
    request_payload_bytes: 0L,
  }
}

///|
fn HttpWire::close(self : HttpWire) -> Unit {
  if !self.closed {
    self.closed = true
    self.client.close()
  }
}

///|
async fn HttpWire::fill(self : HttpWire) -> Bool {
  if self.position < self.pending.length() {
    return true
  }
  match self.chunks.read() {
    Some(bytes) => {
      self.pending = bytes
      self.position = 0
      true
    }
    None => false
  }
}

///|
priv enum LineMode {
  Header
  RawHeader
  ChunkMetadata
}

///|
/// Only the raw header callback can admit a final unterminated line.
/// None means the peer closed before the next complete line.
async fn HttpWire::line_bytes(self : HttpWire, mode : LineMode) -> Bytes? {
  let line = Buffer()
  for ;; {
    guard self.fill() else {
      return if mode is RawHeader && !line.is_empty() {
        Some(line.to_bytes())
      } else {
        None
      }
    }
    let pending = self.pending[self.position:]
    let newline = pending.find(b"\n")
    let count = newline.unwrap_or(pending.length())
    let consumed = if newline is Some(_) { count + 1 } else { count }
    if !(mode is ChunkMetadata) {
      self.header_bytes += consumed.to_int64()
      guard self.header_bytes <= MAX_RESPONSE_HEADER_BYTES else {
        raise transfer_error(
          ReceiveFailure,
          "HTTP response headers exceed 1048576 bytes",
        )
      }
    }
    guard line.length() + count <= MAX_HTTP_LINE_BYTES else {
      raise transfer_error(ReceiveFailure, "HTTP line exceeds 65536 bytes")
    }
    self.position += consumed
    let end = if mode is RawHeader { consumed } else { count }
    line.write_bytesview(pending[:end])
    if newline is None {
      continue
    }
    if mode is RawHeader {
      return Some(line.to_bytes())
    }
    guard line.view().last() == Some(b'\r') else {
      raise transfer_error(ReceiveFailure, "HTTP line has no CRLF terminator")
    }
    return Some(Bytes::from_array(line.view()[:line.length() - 1]))
  }
}

///|
fn wire_token(value : StringView) -> Bool {
  if value == "" {
    return false
  }
  for character in value {
    match character {
      'a'..<='z'
      | 'A'..<='Z'
      | '0'..<='9'
      | '!'
      | '#'
      | '$'
      | '%'
      | '&'
      | '\''
      | '*'
      | '+'
      | '-'
      | '.'
      | '^'
      | '_'
      | '`'
      | '|'
      | '~' => ()
      _ => return false
    }
  }
  true
}

///|
fn wire_field(line : String) -> (String, String) raise TransferError {
  guard line.find(":") is Some(colon) && wire_token(line[:colon]) else {
    raise transfer_error(ReceiveFailure, "invalid HTTP header field")
  }
  let value = line[colon + 1:]
  for character in value {
    if (character < ' ' && character != '\t') || character == '\u007f' {
      raise transfer_error(ReceiveFailure, "invalid HTTP header field value")
    }
  }
  (line[:colon].to_owned(), value.trim(chars=" \t").to_owned())
}

///|
fn wire_content_length(value : StringView) -> Int64 raise TransferError {
  guard value != "" else {
    raise transfer_error(ReceiveFailure, "empty Content-Length")
  }
  for character in value {
    guard character >= '0' && character <= '9' else {
      raise transfer_error(ReceiveFailure, "invalid Content-Length")
    }
  }
  @string.parse_int64(value, radix=10) catch {
    _ => raise transfer_error(ReceiveFailure, "Content-Length is too large")
  }
}

///|
async fn HttpWire::response(
  self : HttpWire,
  request_method : HttpMethod,
  capture_header_eof~ : Bool = false,
  response_length? : () -> Int64?,
  status_has_body? : (Int32) -> Bool,
  receive_header? : async (ResponseLine) -> HttpHeader?,
) -> (ResponseHead, Map[@http.CaseInsensitiveString, String]) {
  for interim = 0; ; interim = interim + 1 {
    guard interim <= MAX_INTERIM_RESPONSES else {
      raise transfer_error(ReceiveFailure, "too many informational responses")
    }
    let mode = if receive_header is Some(_) {
      LineMode::RawHeader
    } else {
      Header
    }
    guard self.line_bytes(mode) is Some(status_bytes) &&
      !status_bytes.is_empty() else {
      raise @io.ReaderError::UnexpectedEof
    }
    let status = @utf8.decode_lossy(status_bytes)
      .trim_end(chars="\r\n")
      .to_owned()
    guard status.length() >= 12 &&
      (status.has_prefix("HTTP/1.1 ") || status.has_prefix("HTTP/1.0 ")) &&
      (status.length() == 12 || status.code_unit_at(12) == ' ') else {
      raise transfer_error(ReceiveFailure, "invalid HTTP response status line")
    }
    let code = wire_content_length(status[9:12]).to_int()
    guard code >= 100 && code <= 999 else {
      raise transfer_error(ReceiveFailure, "invalid HTTP response status code")
    }
    let reason = if status.length() == 12 { "" } else { status[13:].to_owned() }
    if receive_header is Some(receive) {
      ignore(receive(Status(code, status_bytes)))
    }
    let response_fields : Array[HttpHeader] = []
    let complete = for fields = 0; ; fields = fields + 1 {
      let line = self.line_bytes(mode)
      let event : ResponseLine = match line {
        None if !capture_header_eof => raise @io.ReaderError::UnexpectedEof
        None => Eof
        Some(b"" | b"\r\n" | b"\n" as bytes) => End(bytes)
        Some(_) if fields >= MAX_HTTP_FIELD_COUNT =>
          raise transfer_error(
            ReceiveFailure,
            "HTTP response headers exceed limits",
          )
        Some(bytes) => Field(bytes)
      }
      // A command can finish a folded field when it sees End or Eof.
      if receive_header is Some(receive) {
        if receive(event) is Some(field) {
          response_fields.push(field)
        }
      } else if event is Field(bytes) {
        let (name, value) = wire_field(wire_text(bytes))
        response_fields.push(http_header(name, value))
      }
      if !(event is Field(_)) {
        break line is Some(_)
      }
    }
    if complete && code < 200 && code != 101 {
      continue
    }
    let values : Map[@http.CaseInsensitiveString, Array[String]] = Map([])
    for field in response_fields {
      if field.name.to_lower() != "set-cookie" {
        let key = @http.CaseInsensitiveString(field.name)
        values.get_or_init(key, () => []).push(field.value)
      }
    }
    let headers = values.map((_, parts) => parts.join(","))
    let (framing, length) = response_framing(
      headers,
      response_has_body(code, request_method, status_has_body?),
      response_length?,
    )
    self.content_length = length
    self.body = match framing {
      Bodyless | FixedLength(0L) => Finished
      FixedLength(length) => Fixed(length)
      Chunked => ChunkSize
      CloseDelimited => UntilClose
    }
    return (
      { code, reason, fields: response_fields, framing, complete, },
      headers,
    )
  }
}

///|
fn response_framing(
  headers : Map[@http.CaseInsensitiveString, String],
  has_body : Bool,
  response_length? : () -> Int64?,
) -> (ResponseFraming, Int64?) raise TransferError {
  if headers.get("Transfer-Encoding") is Some(encoding) {
    let chunked = encoding.to_lower() == "chunked"
    if has_body {
      guard chunked else {
        raise transfer_error(ReceiveFailure, "unsupported HTTP transfer coding")
      }
      return (Chunked, None)
    }
    if chunked && response_length is None {
      return (Bodyless, None)
    }
  }
  // HEAD may advertise a size even though no payload follows.
  let length = if response_length is Some(admitted) {
    let length = admitted()
    if length is Some(n) && n < 0L {
      raise transfer_error(ReceiveFailure, "negative Content-Length")
    }
    length
  } else if headers.get("Content-Length") is Some(value) {
    if has_body {
      Some(wire_content_length(value))
    } else {
      let size = @string.parse_int64(value) catch { _ => -1L }
      if size >= 0L {
        Some(size)
      } else {
        None
      }
    }
  } else {
    None
  }
  if !has_body {
    return (Bodyless, length)
  }
  match length {
    Some(size) => (FixedLength(size), length)
    None => (CloseDelimited, None)
  }
}

///|
fn wire_text(bytes : Bytes) -> String raise TransferError {
  @utf8.decode(bytes) catch {
    _ => raise transfer_error(ReceiveFailure, "invalid HTTP header text")
  }
}

///|
fn HttpWire::take(self : HttpWire, limit : Int32) -> Bytes {
  let start = self.position
  self.position += limit.min(self.pending.length() - start)
  if start == 0 && self.position == self.pending.length() {
    self.pending
  } else {
    self.pending[start:self.position].to_owned()
  }
}

///|
async fn HttpWire::read_some(
  self : HttpWire,
  max_len~ : Int32,
  receive_trailer? : async (Bytes) -> Unit,
  receive_framing? : async (Bytes) -> Unit,
) -> BodyRead {
  for ;; {
    match self.body {
      Finished => return End
      Fixed(remaining) | ChunkData(remaining) => {
        let fixed = self.body is Fixed(_)
        guard self.fill() else {
          return Incomplete(if fixed { FixedPayload } else { ChunkPayload })
        }
        let bytes = self.take(remaining.min(max_len.to_int64()).to_int())
        let left = remaining - bytes.length().to_int64()
        self.body = if fixed {
          if left == 0L {
            Finished
          } else {
            Fixed(left)
          }
        } else if left == 0L {
          ChunkSeparator
        } else {
          ChunkData(left)
        }
        // Deliver this payload before validating the following chunk separator.
        return Data(bytes)
      }
      UntilClose => {
        guard self.fill() else { return End }
        return Data(self.take(max_len))
      }
      ChunkSize => {
        guard self.line_bytes(ChunkMetadata) is Some(encoded) else {
          return Incomplete(ChunkSizeLine)
        }
        let line = wire_text(encoded)
        let raw = match line.find(";") {
          Some(index) => {
            wire_chunk_extensions(line[index:])
            line[:index].trim_end(chars=" \t")
          }
          None => line[:]
        }
        guard raw != "" else {
          raise transfer_error(ReceiveFailure, "empty HTTP chunk size")
        }
        for character in raw {
          guard character is ('0'..<='9' | 'a'..<='f' | 'A'..<='F') else {
            raise transfer_error(ReceiveFailure, "invalid HTTP chunk size")
          }
        }
        let length = @string.parse_int64(raw, radix=16) catch {
          _ =>
            raise transfer_error(ReceiveFailure, "HTTP chunk size is too large")
        }
        self.body = if length == 0L { Trailers } else { ChunkData(length) }
        if receive_framing is Some(write) {
          write(encoded + b"\r\n")
        }
      }
      ChunkSeparator => {
        for expected in b"\r\n" {
          guard self.fill() else { return Incomplete(ChunkSeparatorBytes) }
          let actual = self.pending[self.position]
          self.position += 1
          guard actual == expected else {
            raise transfer_error(
              ReceiveFailure,
              "invalid HTTP chunk terminator",
            )
          }
        }
        self.body = ChunkSize
        if receive_framing is Some(write) {
          write(b"\r\n")
        }
      }
      Trailers =>
        for fields = 0; ; fields = fields + 1 {
          guard self.line_bytes(ChunkMetadata) is Some(bytes) else {
            return Incomplete(TrailerFields)
          }
          if bytes.is_empty() {
            self.body = Finished
            if receive_framing is Some(write) {
              write(b"\r\n")
            }
            return End
          }
          guard fields < MAX_HTTP_FIELD_COUNT else {
            raise transfer_error(ReceiveFailure, "too many HTTP trailer fields")
          }
          let line = if receive_trailer is Some(_) {
            @utf8.decode_lossy(bytes, ignore_bom=false)
          } else {
            wire_text(bytes)
          }
          let (name, _) = wire_field(line)
          if name.to_lower() == "set-cookie" {
            raise transfer_error(
              ReceiveFailure,
              "Set-Cookie is not supported in HTTP trailers",
            )
          }
          if receive_framing is Some(_) || receive_trailer is Some(_) {
            let raw = bytes + b"\r\n"
            if receive_framing is Some(write) {
              write(raw)
            }
            if receive_trailer is Some(receive) {
              receive(raw)
            }
          }
        }
    }
  }
}

///|
fn response_has_body(
  code : Int32,
  request_method : HttpMethod,
  status_has_body? : (Int32) -> Bool,
) -> Bool {
  if request_method == Head ||
    code < 200 ||
    (request_method == Connect && code < 300) {
    return false
  }
  match status_has_body {
    Some(selected) => selected(code)
    None => !(code is (204 | 205 | 304))
  }
}
