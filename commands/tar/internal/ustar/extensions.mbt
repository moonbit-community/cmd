///|
pub(all) struct PaxOptions {
  delete : Array[@fswalk.Glob]
  header_name : String
  global_name : String
}

///|
fn PaxOptions::deleted(self : PaxOptions, key : String) -> Bool {
  self.delete.any(pattern => pattern.matches(key))
}

///|
priv struct Attributes {
  label : String?
  path : String?
  link : String?
  size : Int64?
  mtime : (Int64, Int32)?
  uid : Int64?
  gid : Int64?
  user : String?
  group : String?
}

///|
let no_attributes : Attributes = {
  label: None,
  path: None,
  link: None,
  size: None,
  mtime: None,
  uid: None,
  gid: None,
  user: None,
  group: None,
}

///|
fn long_name(payload : BytesView) -> String raise {
  let end = payload.find(b"\x00").unwrap_or(payload.length())
  guard end > 0 && payload[end:].iter().all(byte => byte == 0) else {
    raise @archivefs.ArchiveError("invalid GNU long name")
  }
  @utf8.decode(payload[:end], ignore_bom=false)
}

///|
fn decimal(text : StringView) -> Int64 raise {
  guard !text.is_empty() && text.iter().all(c => c is ('0'..<='9')) else {
    raise @archivefs.ArchiveError("invalid PAX number")
  }
  @string.parse_int64(text, radix=10) catch {
    _ => raise @archivefs.ArchiveError("PAX numeric overflow")
  }
}

///|
fn pax_time(text : String) -> (Int64, Int32) raise {
  let negative = text.has_prefix("-")
  let value = text.strip_prefix("-").unwrap_or(text)
  let (seconds, nanos) = match value.split_once(".") {
    Some((whole, digits)) => {
      guard !digits.is_empty() && digits.iter().all(c => c is ('0'..<='9')) else {
        raise @archivefs.ArchiveError("invalid PAX timestamp")
      }
      let fraction = digits[:digits.length().min(9)].to_owned().pad_end(9, '0')
      (decimal(whole), @string.parse_int(fraction, radix=10))
    }
    None => (decimal(value), 0)
  }
  if !negative {
    (seconds, nanos)
  } else if nanos == 0 {
    (-seconds, 0)
  } else {
    (-seconds - 1L, 1000000000 - nanos)
  }
}

///|
fn PaxOptions::decode(
  self : PaxOptions,
  data : BytesView,
  initial : Attributes,
  global~ : Bool = false,
) -> Attributes raise {
  let mut fields = initial
  for start = 0; start < data.length(); {
    // The length includes its own decimal digits, the space and the final LF.
    // The value itself can contain newlines or equals signs.
    let rest = data[start:]
    guard rest.find(b" ") is Some(space) else {
      raise @archivefs.ArchiveError("missing PAX record length")
    }
    let length = decimal(@utf8.decode(rest[:space], ignore_bom=false))
    guard length >= (space + 4).to_int64() &&
      length <= rest.length().to_int64() &&
      rest[length.to_int() - 1] == b'\n' else {
      raise @archivefs.ArchiveError("invalid PAX record length")
    }
    let record = rest[space + 1:length.to_int() - 1]
    guard record.find(b"=") is Some(eq) && eq > 0 else {
      raise @archivefs.ArchiveError("invalid PAX keyword")
    }
    let key = @utf8.decode(record[:eq], ignore_bom=false)
    if key.has_prefix("GNU.sparse.") || key == "SCHILY.realsize" {
      raise @archivefs.ArchiveError("unsupported sparse tar member")
    }
    if key is ("GNU.volume.filename" | "GNU.volume.offset" | "GNU.volume.size") {
      raise @archivefs.ArchiveError("unsupported multi-volume tar member")
    }
    if !self.deleted(key) {
      fields = fields.apply(key, record[eq + 1:], global~)
    }
    continue start + length.to_int()
  }
  fields
}

///|
fn Attributes::apply(
  self : Attributes,
  key : String,
  raw : BytesView,
  global~ : Bool,
) -> Attributes raise {
  // Unrecognized vendor attributes can contain arbitrary binary data.
  fn value() -> String raise {
    guard raw.find(b"\x00") is None else {
      raise @archivefs.ArchiveError("NUL in PAX value")
    }
    @utf8.decode(raw, ignore_bom=false)
  }
  fn id() -> Int64? raise {
    if raw.is_empty() {
      None
    } else {
      Some(decimal(value()))
    }
  }
  if key is ("path" | "linkpath" | "size") && (global || raw.is_empty()) {
    raise @archivefs.ArchiveError("invalid PAX member field: " + key)
  }
  match key {
    "GNU.volume.label" if global => { ..self, label: Some(value()), }
    "path" => { ..self, path: Some(value()), }
    "linkpath" => { ..self, link: Some(value()), }
    "size" => { ..self, size: Some(decimal(value())), }
    "uid" => { ..self, uid: id(), }
    "gid" => { ..self, gid: id(), }
    "uname" =>
      { ..self, user: if raw.is_empty() { None } else { Some(value()) }, }
    "gname" =>
      { ..self, group: if raw.is_empty() { None } else { Some(value()) }, }
    "mtime" =>
      {
        ..self,
        mtime: if raw.is_empty() {
          None
        } else {
          Some(pax_time(value()))
        },
      }
    _ => self
  }
}
