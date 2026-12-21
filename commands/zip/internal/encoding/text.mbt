///|
pub(all) enum LineEndings {
  Preserve
  ToCRLF
  FromCRLF
}

///|
// Info-ZIP distinguishes binary controls from whitespace. A buffer with
// only whitespace has no printable byte to trigger conversion.
priv enum Content {
  Binary
  Text
  Whitespace
}

///|
fn classify(bytes : BytesView) -> Content {
  let mut printable = false
  for byte in bytes {
    match byte {
      b'\x00'..<=b'\x06' | b'\x0e'..<=b'\x19' | b'\x1c'..<=b'\x1f' =>
        return Binary
      b'\x20'..<=b'\xff' => printable = true
      _ => ()
    }
  }
  if printable {
    Text
  } else {
    Whitespace
  }
}

///|
fn LineEndings::translate(
  self : LineEndings,
  bytes : Bytes,
  remaining : Int32,
) -> Bytes raise @archivefs.ArchiveError {
  let result = @buffer.Buffer()
  match self {
    Preserve => return bytes
    ToCRLF => {
      let mut start = 0
      for i, byte in bytes {
        if byte == b'\n' {
          guard result.length() + bytes.length() - start < remaining else {
            raise @archivefs.ArchiveError("uncompressed size limit exceeded")
          }
          result.write_bytesview(bytes[start:i])
          result.write_byte(b'\r')
          start = i
        }
      }
      if result.length() == 0 {
        return bytes
      }
      result.write_bytesview(bytes[start:])
    }
    FromCRLF => {
      let mut start = 0
      for i, byte in bytes {
        if byte == b'\r' && (i + 1 == bytes.length() || bytes[i + 1] == b'\n') {
          result.write_bytesview(bytes[start:i])
          start = i + 1
        }
      }
      let end = if bytes.get(bytes.length() - 1) == Some(b'\x1a') {
        bytes.length() - 1
      } else {
        bytes.length()
      }
      if start == 0 && end == bytes.length() {
        return bytes
      }
      result.write_bytesview(bytes[start:end])
    }
  }
  result.to_bytes()
}
