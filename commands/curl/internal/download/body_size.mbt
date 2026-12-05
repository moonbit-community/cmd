///|
priv struct BodySize {
  limit : Int64
  mut received : Int64
}

///|
fn BodySize::new(limit : Int64) -> BodySize raise TransferError {
  guard limit >= 0L else {
    raise transfer_error(
      ProtocolFailure,
      "maximum file size must not be negative",
    )
  }
  { limit, received: 0L, }
}

///|
async fn BodySize::write(
  self : BodySize,
  bytes : Bytes,
  sink : TransferSink,
  observer : (async (TransferEvent) -> Unit)?,
  offset : Int64,
  opening_bytes? : Int32,
) -> Unit {
  let length = bytes.length()
  let accepted = if self.limit > 0L {
    (self.limit - self.received).min(length.to_int64()).to_int()
  } else {
    length
  }
  self.received += accepted.to_int64()
  if accepted > 0 {
    sink.start(
      observer,
      offset,
      opening_bytes=opening_bytes.unwrap_or(CURL_MAX_WRITE_SIZE).min(accepted),
    )
    sink.write(
      if accepted == length {
        bytes
      } else {
        bytes[:accepted].to_owned()
      },
    )
  }
  if accepted < length {
    sink.flush()
    raise transfer_error(
      FileSizeFailure,
      "Exceeded the maximum allowed file size (\{self.limit}) with \{self.received} bytes",
    )
  }
}
