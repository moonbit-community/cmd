///|
fn quoted_field(value : String, escape : Bool) -> String raise UsageError {
  if value.contains("\r") || value.contains("\n") {
    raise UsageError("--form: invalid multipart name")
  }
  if escape {
    value.replace_all(old="\\", new="\\\\").replace_all(old="\"", new="\\\"")
  } else {
    value.replace_all(old="\"", new="%22")
  }
}

///|
async fn multipart(options : Options) -> Unit {
  guard @env.rand(16) is Some(seed) else {
    raise UsageError("cannot generate a multipart boundary")
  }
  let boundary = "------------------------" +
    @base64.encode(seed)
    .replace_all(old="=", new="")
    .replace_all(old="/", new="_")
  let buffer = @buffer.Buffer()
  fn text(value : String) -> Unit {
    buffer.write_bytesview(@utf8.encode(value))
  }
  for (entry, literal) in options.forms {
    guard entry.split_once("=") is Some((key, value)) else {
      raise UsageError("--form: expected name=value")
    }
    let name = quoted_field(key.to_owned(), options.form_escape)
    text("--\{boundary}\r\nContent-Disposition: form-data; name=\"\{name}\"")
    let fields = if literal { [value] } else { value.split(";").to_array() }
    let content = fields[0].to_owned()
    let mut filename = if !literal && content.has_prefix("@") {
      Some(@fsops.basename(content[1:].to_owned()))
    } else {
      None
    }
    let mut media_type = if filename is Some(_) {
      Some("application/octet-stream")
    } else {
      None
    }
    for attribute in fields[1:] {
      if attribute.strip_prefix("type=") is Some(t) &&
        !t.contains("\r") &&
        !t.contains("\n") {
        media_type = Some(t.to_owned())
      } else if attribute.strip_prefix("filename=") is Some(n) {
        filename = Some(n.to_owned())
      } else {
        raise UsageError("--form: unsupported multipart attribute")
      }
    }
    if filename is Some(filename) {
      let safe = quoted_field(filename, options.form_escape)
      text("; filename=\"\{safe}\"")
    }
    if media_type is Some(t) {
      text("\r\nContent-Type: " + t)
    }
    text("\r\n\r\n")
    if !literal && (content.has_prefix("@") || content.has_prefix("<")) {
      buffer.write_bytesview(read_data_file(content[1:].to_owned()))
    } else {
      text(content)
    }
    text("\r\n")
  }
  text("--\{boundary}--\r\n")
  options.body = @netops.BytesBody(buffer.to_bytes())
  if !options.suppressed_headers.contains("content-type") {
    let suffix = "; boundary=" + boundary
    for i, h in options.headers {
      if h.name.to_lower() == "content-type" {
        options.headers[i] = @netops.http_header(h.name, h.value + suffix)
        return
      }
    }
    options.headers.push(
      @netops.http_header("Content-Type", "multipart/form-data" + suffix),
    )
  }
}

///|
async fn time_condition(value : String) -> @netops.HttpHeader {
  let (name, arg) = match value {
    ['-', .. rest] => ("If-Unmodified-Since", rest)
    ['=', .. rest] => ("Last-Modified", rest)
    ['+', .. rest] => ("If-Modified-Since", rest)
    _ => ("If-Modified-Since", value[:])
  }
  let date = if arg.contains(",") && arg.has_suffix(" GMT") {
    arg.to_owned()
  } else {
    let seconds = if arg.strip_prefix("@") is Some(s) {
      @string.parse_int64(s)
    } else {
      @fs.mtime(arg.to_owned()).0
    }
    @time_zone.format(
      @time_zone.load(utc=true).at_unix(seconds),
      "%a, %d %b %Y %H:%M:%S GMT",
    )
  }
  @netops.http_header(name, date)
}
