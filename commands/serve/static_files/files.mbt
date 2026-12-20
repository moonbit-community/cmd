///|
fn hex(byte : Byte) -> Int32 {
  match byte {
    b'0'..<=b'9' => byte.to_int() - b'0'.to_int()
    b'a'..<=b'f' => byte.to_int() - b'a'.to_int() + 10
    b'A'..<=b'F' => byte.to_int() - b'A'.to_int() + 10
    _ => -1
  }
}

///|
fn decoded_path(path : StringView) -> StringView? {
  guard path.contains("%") else { return Some(path) }
  let raw = @utf8.encode(path)
  let bytes = FixedArray::make(raw.length(), b'\x00')
  let mut used = 0
  let mut i = 0
  while i < raw.length() {
    if raw[i] == b'%' {
      guard i + 2 < raw.length() else { return None }
      let high = hex(raw[i + 1])
      let low = hex(raw[i + 2])
      guard high >= 0 && low >= 0 else { return None }
      bytes[used] = ((high << 4) | low).to_byte()
      i += 3
    } else {
      bytes[used] = raw[i]
      i += 1
    }
    used += 1
  }
  let path = @utf8.decode(
    bytes.unsafe_reinterpret_as_bytes()[:used],
    ignore_bom=false,
  ) catch {
    _ => return None
  }
  Some(path[:])
}

///|
fn request_path(target : String) -> String? {
  guard target.has_prefix("/") else { return None }
  guard decoded_path(target.before("?").unwrap_or(target[:])) is Some(path) else {
    return None
  }
  for c in path {
    if c < ' ' || c == '\u{7f}' || c == '\\' || c == ':' {
      return None
    }
  }
  let relative = StringBuilder()
  for part in path.split("/") {
    if part.is_empty() {
      continue
    }
    // Reject trailing aliases and device names consistently across platforms.
    guard !part.has_suffix(".") && !part.has_suffix(" ") else { return None }
    match part.before(".").unwrap_or(part).to_lower() {
      "con"
      | "prn"
      | "aux"
      | "nul"
      | "com1"
      | "com2"
      | "com3"
      | "com4"
      | "com5"
      | "com6"
      | "com7"
      | "com8"
      | "com9"
      | "lpt1"
      | "lpt2"
      | "lpt3"
      | "lpt4"
      | "lpt5"
      | "lpt6"
      | "lpt7"
      | "lpt8"
      | "lpt9" => return None
      _ => ()
    }
    if !relative.is_empty() {
      relative.write_char('/')
    }
    relative.write_view(part)
  }
  Some(relative.to_string())
}

///|
fn inside_root(root : String, path : String) -> Bool {
  let separator = if @async.platform is Windows { "\\" } else { "/" }
  let prefix = if root.has_suffix(separator) { root } else { root + separator }
  path == root || path.has_prefix(prefix)
}

///|
fn mime_type(path : String) -> String {
  let suffix = match path.rev_split_once(".") {
    Some((_, ext)) => ext
    None => path[:]
  }
  match suffix.to_lower() {
    "html" | "htm" => "text/html"
    "css" => "text/css"
    "js" | "mjs" => "text/javascript"
    "json" | "map" => "application/json"
    "txt" | "md" | "log" => "text/plain"
    "xml" => "application/xml"
    "wasm" => "application/wasm"
    "svg" => "image/svg+xml"
    "png" => "image/png"
    "jpg" | "jpeg" => "image/jpeg"
    "gif" => "image/gif"
    "webp" => "image/webp"
    "avif" => "image/avif"
    "ico" => "image/vnd.microsoft.icon"
    "pdf" => "application/pdf"
    "zip" => "application/zip"
    "gz" => "application/gzip"
    "woff" => "font/woff"
    "woff2" => "font/woff2"
    "ttf" => "font/ttf"
    "otf" => "font/otf"
    "mp3" => "audio/mpeg"
    "ogg" => "audio/ogg"
    "wav" => "audio/wav"
    "mp4" => "video/mp4"
    "webm" => "video/webm"
    _ => "application/octet-stream"
  }
}

///|
async fn empty_response(
  connection : @http.ServerConnection,
  code : Int32,
  reason : String,
) -> Unit {
  connection.send_response(code, reason, extra_headers={ "Content-Length": "0" })
}

///|
async fn open_file(root : String, relative : String) -> (@fs.File, Bool)? {
  let path = @fs.realpath(root + "/" + relative)
  guard inside_root(root, path) else { return None }
  match @fs.kind(path) {
    Regular => Some((@fs.open(path, mode=ReadOnly), false))
    Directory => {
      let index = @fs.realpath(path + "/index.html")
      guard inside_root(root, index) && @fs.kind(index) is Regular else {
        return None
      }
      Some((@fs.open(index, mode=ReadOnly), true))
    }
    _ => None
  }
}

///|
/// Respond to one request under this directory's root.
/// The caller owns the listener, routing, access policy and cancellation.
/// For a mounted route, `path` is the slash-prefixed URL path after removing
/// the mount prefix, still percent-encoded. It defaults to `request.path`.
/// Redirects preserve the original request target's prefix and query.
/// Serve a trusted, stable directory: canonicalization and open are separate
/// operations and cannot prevent hostile concurrent filesystem replacement.
pub async fn Directory::serve(
  self : Directory,
  request : @http.RequestHeader,
  connection : @http.ServerConnection,
  path? : String,
) -> Unit {
  let root = self.root
  guard request.meth is (Get | Head) else {
    connection.send_response(405, "Method Not Allowed", extra_headers={
      "Content-Length": "0",
      "Allow": "GET, HEAD",
    })
    return
  }
  guard request_path(path.unwrap_or(request.path)) is Some(relative) else {
    empty_response(connection, 400, "Bad Request")
    return
  }
  // Resolve and check the actual target, including index.html symlinks.
  // Path-based public APIs cannot close concurrent replacement races.
  let opened = open_file(root, relative) catch { _ => None }
  guard opened is Some((file, index)) else {
    empty_response(connection, 404, "Not Found")
    return
  }
  defer file.close()
  let raw_path = request.path.before("?").unwrap_or(request.path[:])
  if index && !raw_path.has_suffix("/") {
    connection.send_response(301, "Moved Permanently", extra_headers={
      "Content-Length": "0",
      "Location": "/" +
      raw_path.trim_start(chars="/").to_owned() +
      "/" +
      request.path[raw_path.length():].to_owned(),
    })
    return
  }
  guard file.kind() is Regular else {
    empty_response(connection, 404, "Not Found")
    return
  }
  let size = file.size()
  let mime = mime_type(if index { "index.html" } else { relative })
  connection.send_response(200, "OK", extra_headers={
    "Content-Length": size.to_string(),
    "Content-Type": mime,
    "X-Content-Type-Options": "nosniff",
  })
  if request.meth is Head || size == 0 {
    return
  }
  let buffer : FixedArray[Byte] = FixedArray::make(size.min(65536L).to_int(), 0)
  let bytes = buffer.unsafe_reinterpret_as_bytes()
  let mut remaining = size
  while remaining > 0 {
    let n = file.read_into(
      buffer.mut_view(end=remaining.min(buffer.length().to_int64()).to_int()),
    )
    guard n > 0 else { fail("file shortened during response") }
    connection.write(bytes[:n])
    remaining -= n.to_int64()
  }
}
