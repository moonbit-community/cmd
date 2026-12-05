///|
pub struct PatchColors {
  priv header : Bytes
  priv line_number : Bytes
  priv added : Bytes
  priv deleted : Bytes
  priv reset : Bytes
}

///|
priv enum Ink {
  Header
  LineNumber
  Added
  Deleted
  Reset
}

///|
fn put_color(out : @buffer.Buffer, palette : PatchColors?, ink : Ink) -> Unit {
  if palette is Some(p) {
    out.write_bytesview(
      match ink {
        Header => p.header
        LineNumber => p.line_number
        Added => p.added
        Deleted => p.deleted
        Reset => p.reset
      },
    )
  }
}

///|
/// GNU keeps assignments preceding a malformed palette. It disables color for
/// the first output, then reuses those assignments for later file comparisons.
pub fn PatchColors::parse(value : String) -> (PatchColors, Bytes) {
  let bytes = @utf8.encode(value)
  let codes : Map[String, Bytes] = {
    "lc": b"\x1b[",
    "rc": b"m",
    "ec": b"",
    "rs": b"0",
    "hd": b"1",
    "ad": b"32",
    "de": b"31",
    "ln": b"36",
  }
  let diagnostic = @buffer.Buffer()
  let mut i = 0
  while i < bytes.length() {
    if bytes[i] == b':' {
      i += 1
      continue
    }
    if bytes[i] == b'*' {
      guard @terminal.palette_component(bytes, i + 1, stop_at_equals=true)
        is Some((_, eq)) &&
        eq < bytes.length() &&
        bytes[eq] == b'=' &&
        @terminal.palette_component(bytes, eq + 1) is Some((_, end)) else {
        break
      }
      i = end
      continue
    }
    guard i + 2 < bytes.length() && bytes[i + 2] == b'=' else { break }
    let key = @utf8.decode_lossy(bytes[i:i + 2].to_owned())
    guard codes.contains(key) &&
      @terminal.palette_component(bytes, i + 3) is Some((sequence, end)) else {
      diagnostic.write_bytesview(b"diff: unrecognized prefix: ")
      diagnostic.write_bytesview(bytes[i:i + 2])
      diagnostic.write_byte(b'\n')
      break
    }
    codes[key] = sequence
    i = end
  }
  if i < bytes.length() {
    diagnostic.write_bytesview(b"diff: unparsable value for --palette\n")
  }
  fn sequence(name : String) -> Bytes {
    codes["lc"] + codes[name] + codes["rc"]
  }
  (
    {
      header: sequence("hd"),
      line_number: sequence("ln"),
      added: sequence("ad"),
      deleted: sequence("de"),
      reset: sequence("rs"),
    },
    diagnostic.to_bytes(),
  )
}
