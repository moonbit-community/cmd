///|
pub fn retryable_failure(
  kind : TransferErrorKind,
  status : Int32?,
  retry_on_status~ : ArrayView[Int32] = [],
) -> Bool {
  match kind {
    ConnectionFailure
    | EmptyReplyFailure
    | ReceiveFailure
    | PartialBodyFailure
    | TimeoutFailure => true
    HttpStatusFailure => status is Some(code) && retry_on_status.contains(code)
    InvalidUrl
    | UnsupportedProtocol
    | InvalidMethod
    | TlsFailure
    | ProxyFailure
    | RedirectFailure
    | InputFailure
    | UploadFailure
    | RewindFailure
    | OutputFailure
    | AuthenticationFailure
    | FileSizeFailure
    | ProtocolFailure => false
    MalformedReplyFailure => false
  }
}
