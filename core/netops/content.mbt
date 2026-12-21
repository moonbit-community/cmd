///|
priv enum Coding {
  Identity
  Gzip(@gzip.Decoder)
  Deflate(@zlib.Decoder)
}

///|
/// Track wire bytes separately from the decoded bytes sent to the output.
pub struct ResponseBodyReader {
  priv coding : Coding
  priv buffer : FixedArray[Byte]
  priv rate : Int64
  priv start : Int64
  priv deadline : Int64?
  priv mut received : Int64
}

///|
pub fn ResponseBodyReader::new(
  encoding : String?,
  rate~ : Int64 = 0L,
  deadline? : Int64,
) -> ResponseBodyReader raise TransferError {
  let coding = match encoding.unwrap_or("").trim().to_owned().to_lower() {
    "" | "identity" => Identity
    "gzip" | "x-gzip" => Gzip(@gzip.Decoder())
    "deflate" => Deflate(@zlib.Decoder())
    other =>
      raise transfer_error(
        ReceiveFailure,
        "unsupported content encoding: " + other,
      )
  }
  {
    coding,
    buffer: FixedArray::make(
      if coding is Identity {
        0
      } else {
        65536
      },
      b'\x00',
    ),
    rate,
    start: @async.now(),
    deadline,
    received: 0L,
  }
}

///|
pub async fn ResponseBodyReader::write(
  self : ResponseBodyReader,
  bytes : Bytes,
  output : async (Bytes) -> Unit,
) -> Unit {
  if bytes.is_empty() {
    return
  }
  self.received += bytes.length().to_int64()
  if self.rate > 0L {
    let due = self.start + self.received * 1000L / self.rate
    let until = if self.deadline is Some(limit) { due.min(limit) } else { due }
    for ;; {
      let remaining = until - @async.now()
      if remaining <= 0L {
        break
      }
      @async.sleep(remaining.min(@int.MAX_VALUE.to_int64()).to_int())
    }
    if self.deadline is Some(limit) && @async.now() >= limit {
      raise transfer_error(TimeoutFailure, "Operation timed out")
    }
  }
  if self.coding is Identity {
    output(bytes)
    return
  }
  let mut offset = 0
  for ;; {
    let step = try {
      match self.coding {
        Gzip(decoder) => {
          if decoder.is_finished() {
            decoder.reset()
          }
          decoder.step(bytes[offset:], self.buffer.mut_view())
        }
        Deflate(decoder) => decoder.step(bytes[offset:], self.buffer.mut_view())
        Identity => return
      }
    } catch {
      err =>
        raise transfer_error(
          ReceiveFailure,
          "invalid compressed response: \{err}",
        )
    }
    if step.produced > 0 {
      output(
        self.buffer.unsafe_reinterpret_as_bytes()[:step.produced].to_owned(),
      )
    }
    offset += step.consumed
    if step.status is Done &&
      offset < bytes.length() &&
      self.coding is Deflate(_) {
      raise transfer_error(
        ReceiveFailure,
        "trailing bytes after deflate stream",
      )
    }
    if offset == bytes.length() && !(step.status is NeedMoreOutput) {
      break
    }
  }
}

///|
pub fn ResponseBodyReader::finish(
  self : ResponseBodyReader,
) -> Unit raise TransferError {
  let finished = match self.coding {
    Identity => true
    Gzip(decoder) => decoder.is_finished()
    Deflate(decoder) => decoder.is_finished()
  }
  if self.received > 0L && !finished {
    raise transfer_error(ReceiveFailure, "truncated compressed response")
  }
}
