///|
pub using @socket {type IpProtocolPreference}

///|
/// Override only the direct TCP endpoint. TLS and HTTP retain the URL host.
pub(all) struct DialTarget {
  host : String
  port : UInt16
}

///|
pub(all) struct KeepAlive {
  seconds : Int32
  probes : Int32
}

///|
/// HTTP version sent on the request line.
pub(all) enum HttpVersion {
  Http10
  Http11
}

///|
/// One wire request. Command adapters resolve credentials, cookies, redirects,
/// host spelling and entity headers before entering the transport scope.
pub(all) struct Request {
  target : ParsedUrl
  host : String
  request_method : HttpMethod
  headers : Array[HttpHeader]
  body : RequestBody
  chunked : Bool
}

///|
/// Transport limits share an absolute monotonic deadline across exchanges.
pub(all) struct Transport {
  proxy : ParsedUrl?
  verify_tls : Bool
  connect_timeout_ms : Int32
  idle_timeout_ms : Int32
  deadline_ms : Int64?
}

///|
pub(all) struct ResponseHead {
  code : Int32
  reason : String
  fields : Array[HttpHeader]
  framing : ResponseFraming
  complete : Bool
}

///|
/// Raw response metadata in arrival order, including informational blocks.
/// Bytes retain the line terminator. A callback may delay a field until the
/// next field or block end to unfold it. Eof permits command-specific admission
/// of incomplete blocks. Request and body framing stay in the transport.
pub(all) enum ResponseLine {
  Status(Int32, Bytes)
  Field(Bytes)
  End(Bytes)
  Eof
}

///|
/// Incomplete framing is an observation. A command owns whether any particular
/// EOF position is accepted by its compatibility contract.
pub(all) enum BodyBoundary {
  FixedPayload
  ChunkPayload
  ChunkSizeLine
  ChunkSeparatorBytes
  TrailerFields
}

///|
pub(all) enum BodyRead {
  Data(Bytes)
  End
  Incomplete(BodyBoundary)
}

///|
pub struct ResponseScope {
  priv wire : HttpWire
  priv headers : Map[@http.CaseInsensitiveString, String]
  priv head : ResponseHead
  priv transport : Transport
  priv mut closed : Bool
  priv mut received_bytes : Int64
}

///|
pub fn ResponseScope::head(self : ResponseScope) -> ResponseHead {
  { ..self.head, fields: self.head.fields.copy(), }
}

///|
pub fn ResponseScope::sent_bytes(self : ResponseScope) -> Int64 {
  self.wire.request_payload_bytes
}

///|
pub fn ResponseScope::close(self : ResponseScope) -> Unit {
  if !self.closed {
    self.closed = true
    self.wire.close()
  }
}

///|
fn Transport::timeout(
  self : Transport,
  limit : Int32,
  phase : String,
) -> Int32 raise TransferError {
  match self.deadline_ms {
    None => limit
    Some(deadline) => {
      let remaining = deadline - @async.now()
      guard remaining > 0L else {
        raise transfer_error(
          TimeoutFailure,
          "operation timed out during \{phase}",
        )
      }
      limit.min(remaining.min(2147483647L).to_int())
    }
  }
}

///|
pub async fn ResponseScope::read(
  self : ResponseScope,
  max_len~ : Int32 = 65536,
  receive_trailer? : async (Bytes) -> Unit,
  receive_framing? : async (Bytes) -> Unit,
) -> BodyRead {
  self.read_body(max_len~, receive_trailer?, receive_framing?) catch {
    TransferError(..) as error =>
      raise with_failure_context(
        error,
        failure_context(
          ResponseBody,
          framing=self.head.framing,
          sent_bytes=self.sent_bytes(),
          received_bytes=self.received_bytes,
        ),
      )
    error => raise error
  }
}

///|
async fn ResponseScope::read_body(
  self : ResponseScope,
  max_len~ : Int32,
  receive_trailer? : async (Bytes) -> Unit,
  receive_framing? : async (Bytes) -> Unit,
) -> BodyRead {
  guard !self.closed && max_len > 0 else {
    raise transfer_error(
      ReceiveFailure,
      "response scope is closed or read bound is invalid",
    )
  }
  let timeout = self.transport.timeout(
    self.transport.idle_timeout_ms,
    "response body",
  )
  let result = @async.with_timeout_opt(timeout, () => {
    self.wire.read_some(max_len~, receive_trailer?, receive_framing?)
  }) catch {
    @io.ReaderError::UnexpectedEof =>
      return Incomplete(
        match self.wire.body {
          Fixed(_) => FixedPayload
          ChunkData(_) => ChunkPayload
          ChunkSize => ChunkSizeLine
          ChunkSeparator => ChunkSeparatorBytes
          Trailers => TrailerFields
          _ =>
            raise transfer_error(
              ReceiveFailure,
              "unexpected response EOF state",
            )
        },
      )
    TransferError(..) as error => raise error
    error =>
      raise transfer_error(
        ReceiveFailure,
        "response body read failed: \{error}",
      )
  }
  match result {
    Some(Some(bytes)) => {
      self.received_bytes += bytes.length().to_int64()
      Data(bytes)
    }
    Some(None) => End
    None => raise timeout_error("response body", timeout)
  }
}

///|
/// A header reader may supply the length it admitted for each response block.
/// Returning None selects close-delimited input unless another framing applies.
/// A client may also select which final status codes carry a body. HEAD and
/// successful CONNECT requests always keep their method-specific framing.
pub async fn[T] with_response(
  request : Request,
  transport : Transport,
  consume : async (ResponseScope) -> T,
  http_version~ : HttpVersion = Http11,
  protocol? : @socket.IpProtocolPreference,
  ca_file? : String,
  dial? : DialTarget,
  keepalive? : KeepAlive,
  head_response? : Bool,
  response_length? : () -> Int64?,
  status_has_body? : (Int32) -> Bool,
  receive_header? : async (ResponseLine) -> HttpHeader?,
) -> T {
  guard transport.connect_timeout_ms > 0 && transport.idle_timeout_ms > 0 else {
    raise transfer_error(TimeoutFailure, "timeouts must be greater than zero")
  }
  let wire = open_transport(
    request.target,
    transport,
    protocol?,
    ca_file?,
    dial?,
    keepalive?,
  ) catch {
    TransferError(..) as error =>
      raise with_failure_context(error, failure_context(Connection))
    error => raise error
  }
  let closed = Ref(false)
  defer (if !closed.val { wire.close() })
  let (head, headers) = exchange_request(
    wire,
    request,
    transport,
    http_version,
    framing_method=match head_response {
      Some(true) => Head
      Some(false) if request.request_method is Head => Get
      _ => request.request_method
    },
    receive_header?,
    response_length?,
    status_has_body?,
  )
  let scope = {
    wire,
    head,
    headers,
    transport,
    closed: false,
    received_bytes: 0L,
  }
  defer {
    scope.close()
    closed.val = true
  }
  consume(scope)
}
