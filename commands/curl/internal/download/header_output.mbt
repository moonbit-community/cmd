///|
priv struct HeaderOutput {
  output : TransferOutput
  include_headers : Bool
  pending : Array[Bytes]
  mut sink : TransferSink?
  mut awaiting_name : Bool
  mut suggested_name : String?
}

///|
fn HeaderOutput::new(
  output : TransferOutput,
  include_headers : Bool,
) -> HeaderOutput? {
  let awaiting_name = output is FileOutput(content_disposition=true, ..)
  if output is DiscardOutput || (!include_headers && !awaiting_name) {
    return None
  }
  Some({
    output,
    include_headers,
    awaiting_name,
    pending: [],
    sink: None,
    suggested_name: None,
  })
}

///|
async fn HeaderOutput::open(
  self : HeaderOutput,
  status : Int32,
  length : Int32,
  observer : (async (TransferEvent) -> Unit)?,
) -> TransferSink {
  if self.sink is Some(sink) {
    return sink
  }
  let sink = TransferSink::new(
    self.output,
    status,
    self.suggested_name,
    observer?,
    opening_bytes=length,
  )
  self.sink = Some(sink)
  sink.start(observer, 0L, opening_bytes=length)
  sink
}

///|
async fn HeaderOutput::flush(
  self : HeaderOutput,
  sink : TransferSink,
  observer : (async (TransferEvent) -> Unit)?,
) -> Unit {
  for bytes in self.pending {
    sink.write_header(bytes, observer)
  }
  self.pending.clear()
}

///|
async fn HeaderOutput::line(
  self : HeaderOutput,
  bytes : Bytes,
  field : HttpHeader?,
  status : Int32,
  observer : (async (TransferEvent) -> Unit)?,
) -> Unit {
  if self.awaiting_name && status >= 200 && status < 400 {
    if field is Some(header) {
      match header.name.to_lower() {
        "location" if status >= 300 => {
          let value = header.value
          let end = value
            .find("?")
            .unwrap_or(value.length())
            .min(value.find("#").unwrap_or(value.length()))
          if header_filename(value[:end]) is Some(name) {
            self.suggested_name = Some(name)
          }
        }
        "content-disposition" => {
          if disposition_name(header.value) is Some(name) {
            guard self.sink is None else {
              raise transfer_error(
                OutputFailure,
                "client returned ERROR on write of \{bytes.length()} bytes",
              )
            }
            self.suggested_name = Some(name)
            self.awaiting_name = false
          }
          let sink = self.open(status, bytes.length(), observer)
          self.flush(sink, observer)
        }
        _ => ()
      }
    }
    // -OJ keeps these lines until a server-selected name or the first body bytes.
    if self.awaiting_name {
      if self.include_headers {
        self.pending.push(bytes)
      }
      return
    }
  }
  if self.include_headers {
    self.open(status, bytes.length(), observer).write_header(bytes, observer)
  }
}
