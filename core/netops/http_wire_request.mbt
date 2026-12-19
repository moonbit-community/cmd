///|
fn HttpMethod::wire_name(self : HttpMethod) -> String {
  match self {
    Get => "GET"
    Head => "HEAD"
    Post => "POST"
    Put => "PUT"
    Delete => "DELETE"
    Connect => "CONNECT"
    Options => "OPTIONS"
    Trace => "TRACE"
    Patch => "PATCH"
  }
}

///|
async fn HttpWire::write_transport(
  self : HttpWire,
  bytes : Bytes,
  transport : Transport,
) -> Unit {
  let timeout = transport.timeout(transport.idle_timeout_ms, "request")
  let result = @async.with_timeout_opt(timeout, () => self.client.write(bytes)) catch {
    error =>
      raise transfer_error(ConnectionFailure, "request write failed: \{error}")
  }
  if result is None {
    raise timeout_error("request", timeout)
  }
}

///|
/// A known-size body can omit Content-Length without enabling chunking.
priv enum UploadFraming {
  Unframed
  FixedLength(Int64)
  Chunked
}

///|
priv struct Upload {
  wire : HttpWire
  transport : Transport
  framing : UploadFraming
}

///|
async fn HttpWire::start_exchange(
  self : HttpWire,
  request : Request,
  transport : Transport,
  http_version : HttpVersion,
) -> Upload {
  let text = Buffer()
  text.write_bytesview(
    @utf8.encode(
      request.request_method.wire_name() +
      " " +
      request.target.request_target() +
      (match http_version {
        Http10 => " HTTP/1.0\r\n"
        Http11 => " HTTP/1.1\r\n"
      }),
    ),
  )
  text.write_bytesview(@utf8.encode("Host: " + request.host + "\r\n"))
  let lengths : Array[String] = []
  for field in request.headers {
    let (name, bytes) = field.validated_field()
    if name == "content-length" {
      lengths.push(field.value)
    }
    text.write_bytesview(@utf8.encode(field.name))
    text.write_bytesview(if bytes.is_empty() { b":" } else { b": " })
    text.write_bytesview(bytes)
    text.write_bytesview(b"\r\n")
  }
  let framing : UploadFraming = match lengths {
    [] if request.chunked => Chunked
    [] => Unframed
    [value] =>
      FixedLength(
        wire_content_length(value.trim()) catch {
          _ =>
            raise transfer_error(InputFailure, "invalid request Content-Length")
        },
      )
    _ =>
      raise transfer_error(
        InputFailure,
        "multiple request Content-Length fields",
      )
  }
  if request.chunked && http_version is Http10 {
    raise transfer_error(
      UploadFailure,
      "Chunky upload is not supported by HTTP 1.0",
    )
  }
  if framing is Chunked {
    text.write_bytesview(b"Transfer-Encoding: chunked\r\n")
  }
  text.write_bytesview(b"\r\n")
  self.write_transport(text.to_bytes(), transport)
  { wire: self, transport, framing, }
}

///|
async fn Upload::write(self : Upload, bytes : Bytes) -> Unit {
  if bytes.is_empty() {
    return
  }
  let payload = match self.framing {
    FixedLength(size) => {
      guard bytes.length().to_int64() <= size - self.wire.request_payload_bytes else {
        raise transfer_error(
          InputFailure,
          "request body exceeds Content-Length",
        )
      }
      bytes
    }
    Chunked => {
      let framed = Buffer()
      framed.write_bytesview(
        @utf8.encode(bytes.length().to_string(radix=16) + "\r\n"),
      )
      framed.write_bytesview(bytes)
      framed.write_bytesview(b"\r\n")
      framed.to_bytes()
    }
    Unframed => bytes
  }
  self.wire.write_transport(payload, self.transport)
  self.wire.request_payload_bytes += bytes.length().to_int64()
}

///|
async fn Upload::stream(
  self : Upload,
  input : &@io.BinaryReader,
  source : String,
) -> Unit {
  let chunks = @stream.ChunkReader::new(input)
  for ;; {
    let timeout = self.transport.timeout(
      self.transport.idle_timeout_ms,
      "request body input",
    )
    let result = @async.with_timeout_opt(timeout, () => chunks.read()) catch {
      error =>
        raise transfer_error(InputFailure, "\{source} read failed: \{error}")
    }
    match result {
      Some(Some(bytes)) => self.write(bytes)
      Some(None) => break
      None => raise timeout_error("request body input", timeout)
    }
  }
}

///|
async fn Upload::send(self : Upload, body : RequestBody) -> Unit {
  match body {
    EmptyBody => ()
    BytesBody(bytes) => self.write(bytes)
    FileBody(path) => {
      let file = open_request_file(path)
      defer file.close()
      self.stream(file, "request body")
    }
    StdinBody => self.stream(@stdio.stdin, "standard input")
  }
  match self.framing {
    FixedLength(size) if self.wire.request_payload_bytes != size =>
      raise transfer_error(
        InputFailure,
        "request body is shorter than Content-Length",
      )
    Chunked => self.wire.write_transport(b"0\r\n\r\n", self.transport)
    _ => ()
  }
}
