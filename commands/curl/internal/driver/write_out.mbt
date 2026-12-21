///|
priv struct TransferInfo {
  mut url : String
  mut status : Int32
  mut size : Int64
  mut redirects : Int32
  mut filename : String
  mut fields : Array[@netops.HttpHeader]
  mut verb : String
  mut header_size : Int32
  mut retries : Int32
  mut version : String
  started : Int64
}

///|
fn TransferInfo::new(url : String) -> TransferInfo {
  {
    url,
    status: 0,
    size: 0L,
    redirects: 0,
    filename: "",
    fields: [],
    verb: "GET",
    header_size: 0,
    retries: 0,
    version: "",
    started: @async.now(),
  }
}

///|
fn method_name(verb : @netops.HttpMethod) -> String {
  match verb {
    Get => "GET"
    Head => "HEAD"
    Post => "POST"
    Put => "PUT"
    Delete => "DELETE"
    Connect => "CONNECT"
    Options => "OPTIONS"
    Trace => "TRACE"
    Patch => "PATCH"
  }
}

///|
fn TransferInfo::observe(
  self : TransferInfo,
  event : @download.TransferEvent,
) -> Unit {
  match event {
    ResponseHeader(bytes, ..) => {
      self.header_size += bytes.length()
      if bytes.has_prefix(b"HTTP/1.1") {
        self.version = "1.1"
      }
      if bytes.has_prefix(b"HTTP/1.0") {
        self.version = "1.0"
      }
    }
    ResponseStarted(url~, status~, headers~, ..) => {
      self.status = status
      self.url = url
      self.fields = headers
      self.size = 0L
    }
    Redirected(..) => self.redirects += 1
    OutputStarted(path=Some(path), ..) => self.filename = path
    Progress(received~, ..) | Completed(received~, ..) => self.size = received
    _ => ()
  }
}

///|
fn TransferInfo::header(self : TransferInfo, name : String) -> String {
  self.fields
  .iter()
  .find_first(h => h.name.equal_ignore_ascii_case(name))
  .map(h => h.value)
  .unwrap_or("")
}

///|
fn TransferInfo::redirect_url(self : TransferInfo) -> String {
  guard self.status >= 300 && self.status < 400 else { return "" }
  let location = self.header("location")
  guard !location.is_empty() else { return "" }
  @netops.resolve_location(
    @netops.parse_absolute_url(self.url),
    location,
    encoded_dots=true,
  ).to_url() catch {
    _ => location
  }
}

///|
async fn TransferInfo::write_out(
  self : TransferInfo,
  format : String,
  code : Int32,
  original : String,
  index : Int32,
) -> Unit {
  let elapsed = @async.now() - self.started
  let fraction = (elapsed % 1000L + 1000L).to_string()[1:].to_owned()
  let seconds = (elapsed / 1000L).to_string() + "." + fraction + "000"
  let status = if self.status == 0 { "000" } else { self.status.to_string() }
  let scheme = self.url.split(":").next().unwrap().to_lower().to_owned()
  let fields : Map[String, String] = {
    "http_code": status,
    "response_code": status,
    "exitcode": code.to_string(),
    "url_effective": self.url,
    "url": original,
    "urlnum": index.to_string(),
    "scheme": scheme,
    "num_redirects": self.redirects.to_string(),
    "num_retries": self.retries.to_string(),
    "http_version": self.version,
    "size_download": self.size.to_string(),
    "size_header": self.header_size.to_string(),
    "content_type": self.header("content-type"),
    "num_headers": self.fields.length().to_string(),
    "filename_effective": self.filename,
    "method": self.verb,
    "redirect_url": self.redirect_url(),
    "time_total": seconds,
    "speed_download": (1000L * self.size / elapsed.max(1L)).to_string(),
  }
  let mut stderr = false
  async fn write(value : String) -> Unit {
    if stderr {
      @stdio.stderr.text.write(value)
    } else {
      @stdio.stdout.text.write(value)
    }
  }
  let mut i = 0
  while i < format.length() {
    let start = i
    while i < format.length() && format[i] != '%' && format[i] != '\\' {
      i += 1
    }
    if i > start {
      write(format[start:i].to_owned())
    }
    if i >= format.length() {
      break
    }
    if i + 1 == format.length() {
      write(format[i:].to_owned())
      break
    }
    if format[i] == '\\' {
      match format[i + 1] {
        'n' => write("\n")
        'r' => write("\r")
        't' => write("\t")
        '\\' => write("\\")
        _ => {
          write("\\")
          i += 1
          continue
        }
      }
      i += 2
      continue
    }
    let header = format[i:].has_prefix("%header{")
    if format[i + 1] == '%' {
      write("%")
      i += 2
      continue
    }
    if format[i + 1] != '{' && !header {
      write("%")
      i += 1
      continue
    }
    let begin = i + (if header { 8 } else { 2 })
    guard format[begin:].find("}") is Some(end) else {
      write(format[i:].to_owned())
      break
    }
    let key = format[begin:begin + end].to_owned()
    i = begin + end + 1
    if header {
      write(self.header(key))
      continue
    }
    match key {
      "stderr" => stderr = true
      "stdout" => stderr = false
      "onerror" => if code == 0 { break }
      "json" => {
        let values : Map[String, Json] = Map([])
        for name, value in fields {
          values[name] = match name {
            "http_code" | "response_code" => Json(self.status)
            "size_download"
            | "exitcode"
            | "num_redirects"
            | "num_retries"
            | "size_header"
            | "num_headers"
            | "urlnum"
            | "speed_download"
            | "time_total" =>
              Json(@string.parse_double(value) catch { _ => 0.0 })
            _ => Json::string(value)
          }
        }
        write(Json::object(values).stringify())
      }
      _ =>
        match fields.get(key) {
          Some(value) => write(value)
          None =>
            @stdio.stderr.text.write(
              "curl: unknown --write-out variable: '\{key}'\n",
            )
        }
    }
  }
}
