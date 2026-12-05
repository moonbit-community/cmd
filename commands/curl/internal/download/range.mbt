///|
priv enum FileRange {
  From(Int64, length~ : Int64?)
  Suffix(Int64)
  Invalid
}

///|
pub struct ByteRange {
  wire : String
  priv selection : FileRange
}

///|
fn range_number(text : StringView) -> (Int64?, Int32) {
  let mut n = 0L
  let mut i = 0
  while i < text.length() && text[i] is ('0'..<='9') {
    let digit = (text[i].to_int() - '0'.to_int()).to_int64()
    if n > (@int64.MAX_VALUE - digit) / 10L {
      return (None, 0)
    }
    n = n * 10L + digit
    i += 1
  }
  (if i == 0 { None } else { Some(n) }, i)
}

///|
pub fn ByteRange::parse(text : String) -> (ByteRange, String?) {
  let (first, dash) = range_number(text[:])
  if first is Some(start) && (dash == text.length() || text[dash] != '-') {
    return (
      { wire: start.to_string() + "-", selection: From(start, length=None), },
      Some(
        "A specified range MUST include at least one dash (-). Appending one for you",
      ),
    )
  }
  let warning = if text.iter().all(c => c is ('0'..<='9' | '-' | ',')) {
    None
  } else {
    Some(
      "Invalid character is found in given range. A specified range MUST have only digits in 'start'-'stop'. The server's response to this request is uncertain.",
    )
  }
  // HTTP sends the full expression. The file protocol consumes its first interval.
  let selection : FileRange = if dash >= text.length() || text[dash] != '-' {
    Invalid
  } else {
    match (first, range_number(text[dash + 1:]).0) {
      (None, Some(0L)) => Invalid
      (None, Some(n)) => Suffix(n)
      (start, None) => From(start.unwrap_or(0L), length=None)
      (Some(start), Some(end)) if start > end || end - start == @int64.MAX_VALUE =>
        Invalid
      (Some(start), Some(end)) => From(start, length=Some(end - start + 1L))
    }
  }
  ({ wire: text, selection, }, warning)
}

///|
fn ByteRange::file_span(
  self : ByteRange,
  size : Int64,
  directory~ : Bool,
) -> (Int64, Int64?) raise FileTransferError {
  let (start, length) = match self.selection {
    Invalid =>
      raise FileTransferError(
        33, "Requested range was not delivered by the server",
      )
    From(start, length~) => (start, length)
    Suffix(n) => (size - n, Some(n))
  }
  if start > 0L && (directory || start > size) {
    raise FileTransferError(36, "failed to resume file:// transfer")
  }
  // A failed file seek returns -1, which curl also accepts when that was
  // precisely the requested offset. The descriptor stays at its initial position.
  if start < -1L || (directory && start != 0L) {
    raise FileTransferError(36, "Could not resume download")
  }
  (start.max(0L), length)
}
