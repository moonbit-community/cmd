///|
async fn exchange_request(
  wire : HttpWire,
  request : Request,
  transport : Transport,
  http_version : HttpVersion,
  framing_method~ : HttpMethod,
  response_length? : () -> Int64?,
  status_has_body? : (Int32) -> Bool,
  receive_header? : async (ResponseLine) -> HttpHeader?,
) -> (ResponseHead, Map[@http.CaseInsensitiveString, String]) {
  try {
    let upload = wire.start_exchange(request, transport, http_version)
    upload.send(request.body)
  } catch {
    TransferError(..) as error =>
      raise with_failure_context(
        error,
        failure_context(Request, sent_bytes=wire.request_payload_bytes),
      )
    error =>
      raise transfer_error(
        ConnectionFailure,
        "HTTP request failed: \{error}",
        context=failure_context(Request, sent_bytes=wire.request_payload_bytes),
      )
  }
  let context = failure_context(
    ResponseHeaders,
    sent_bytes=wire.request_payload_bytes,
  )
  try {
    let timeout = transport.timeout(
      transport.idle_timeout_ms,
      "response headers",
    )
    let result = @async.with_timeout_opt(timeout, () => {
      wire.response(
        framing_method,
        capture_header_eof=true,
        response_length?,
        status_has_body?,
        receive_header?,
      )
    })
    guard result is Some(response) else {
      raise timeout_error("response headers", timeout)
    }
    response
  } catch {
    @io.ReaderError::UnexpectedEof if wire.header_bytes == 0L =>
      raise transfer_error(
        EmptyReplyFailure,
        "server returned an empty reply",
        context~,
      )
    @io.ReaderError::UnexpectedEof =>
      raise transfer_error(
        ReceiveFailure,
        "response headers ended before completion",
        context~,
      )
    TransferError(..) as error => raise with_failure_context(error, context)
    error =>
      raise transfer_error(
        ReceiveFailure,
        "response header read failed: \{error}",
        context~,
      )
  }
}
