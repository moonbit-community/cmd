///|
priv struct RequestData {
  groups : Array[Options]
  mut post : @buffer.Buffer?
  mut query : @buffer.Buffer?
  mut range : @download.ByteRange?
}

///|
fn RequestData::new() -> RequestData {
  { groups: [], post: None, query: None, range: None, }
}

///|
fn is_post_option(name : String) -> Bool {
  name
  is ("data"
  | "data-ascii"
  | "data-raw"
  | "data-binary"
  | "data-urlencode"
  | "json")
}

///|
fn without_line_endings(data : Bytes) -> Bytes {
  let output = @buffer.Buffer(capacity=data.length())
  for byte in data {
    if byte != b'\r' && byte != b'\n' && byte != b'\x00' {
      output.write_byte(byte)
    }
  }
  output.to_bytes()
}

///|
fn url_encode(data : Bytes, form~ : Bool = false) -> Bytes {
  let output = @buffer.Buffer(capacity=data.length())
  let digits = b"0123456789ABCDEF"
  for byte in data {
    let value = byte.to_int()
    if (value >= 0x41 && value <= 0x5A) ||
      (value >= 0x61 && value <= 0x7A) ||
      (value >= 0x30 && value <= 0x39) ||
      byte == b'-' ||
      byte == b'.' ||
      byte == b'_' ||
      byte == b'~' {
      output.write_byte(byte)
    } else if form && byte == b' ' {
      output.write_byte(b'+')
    } else {
      output.write_byte(b'%')
      output.write_byte(digits[value >> 4])
      output.write_byte(digits[value & 0x0F])
    }
  }
  output.to_bytes()
}

///|
priv suberror DataReadError {
  DataReadError(String)
}

///|
async fn read_data_file(path : String) -> Bytes {
  try {
    if path == "-" {
      @stdio.stdin.read_all().binary()
    } else {
      @fs.read_file(path).binary()
    }
  } catch {
    _ => raise DataReadError(path)
  }
}

///|
async fn encoded_field(value : Bytes) -> Bytes {
  let (name, bytes) = if value.find(b"=") is Some(index) {
    (value[:index], value[index + 1:].to_owned())
  } else if value.find(b"@") is Some(index) {
    let bytes = read_data_file(variable_text(value[index + 1:]))
    if bytes.is_empty() {
      return b""
    }
    (value[:index], bytes)
  } else {
    (value[:0], value)
  }
  let encoded = url_encode(bytes, form=true)
  if name.is_empty() {
    encoded
  } else {
    name.to_owned() + b"=" + encoded
  }
}

///|
async fn RequestData::append(
  self : RequestData,
  option : String,
  value : Bytes,
) -> Unit {
  if option == "url-query" {
    let field = if value.has_prefix(b"+") {
      value[1:].to_owned()
    } else {
      encoded_field(value)
    }
    match self.query {
      None => {
        let buffer = @buffer.Buffer()
        buffer.write_bytesview(field)
        self.query = Some(buffer)
      }
      Some(buffer) => {
        if buffer.length().to_int64() + field.length().to_int64() + 1L >=
          100000L {
          raise ConfigOptionError("--url-query", "out of memory")
        }
        buffer.write_byte(b'&')
        buffer.write_bytesview(field)
      }
    }
    return
  }
  let bytes = if option == "data-urlencode" {
    encoded_field(value)
  } else if option != "data-raw" && value.has_prefix(b"@") {
    let raw = read_data_file(variable_text(value[1:]))
    if option is ("data" | "data-ascii") {
      without_line_endings(raw)
    } else {
      raw
    }
  } else {
    value
  }
  let buffer = match self.post {
    Some(buffer) => buffer
    None => {
      let buffer = @buffer.Buffer()
      self.post = Some(buffer)
      buffer
    }
  }
  if !buffer.is_empty() && option != "json" {
    buffer.write_byte(b'&')
  }
  buffer.write_bytesview(bytes)
}

///|
fn query_text(bytes : BytesView) -> String raise @utf8.Malformed {
  guard bytes.find(b"%") is Some(first) else {
    return @utf8.decode(bytes, ignore_bom=false)
  }
  let digits = b"0123456789ABCDEF"
  let out = @buffer.Buffer(capacity=bytes.length())
  let mut start = 0
  let mut i = first
  while i + 2 < bytes.length() {
    if bytes[i] == b'%' &&
      @netops.hex_value(bytes[i + 1].to_char()) is Some(hi) &&
      @netops.hex_value(bytes[i + 2].to_char()) is Some(lo) {
      out.write_bytesview(bytes[start:i + 1])
      out.write_byte(digits[hi])
      out.write_byte(digits[lo])
      i += 3
      start = i
    } else {
      i += 1
    }
  }
  if start == 0 {
    return @utf8.decode(bytes, ignore_bom=false)
  }
  out.write_bytesview(bytes[start:])
  @utf8.decode(out.to_bytes(), ignore_bom=false)
}

///|
fn append_query(url : String, query : String) -> String {
  let split = url.find("#").unwrap_or(url.length())
  let base = url[:split]
  let fragment = url[split:]
  match base.split_once("?") {
    Some((path, existing)) if existing.is_empty() && query.is_empty() =>
      path.to_owned() + fragment.to_owned()
    Some((_, existing)) =>
      base.to_owned() +
      (if existing.is_empty() || existing.has_suffix("&") { "" } else { "&" }) +
      query +
      fragment.to_owned()
    None if query.is_empty() => url
    None => base.to_owned() + "?" + query + fragment.to_owned()
  }
}
