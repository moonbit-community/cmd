///|
pub fn retryable_failure(kind : TransferErrorKind, status : Int32?) -> Bool {
  match kind {
    ConnectionFailure
    | EmptyReplyFailure
    | ReceiveFailure
    | PartialBodyFailure
    | TimeoutFailure => true
    HttpStatusFailure =>
      match status {
        Some(408 | 429 | 500 | 502 | 503 | 504) => true
        _ => false
      }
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
