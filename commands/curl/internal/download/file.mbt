///|
pub(all) suberror FileTransferError {
  FileTransferError(Int32, String)
}

///|
fn local_path(url : String) -> String raise FileTransferError {
  let rest = url[5:]
  let end = rest
    .find("?")
    .unwrap_or(rest.length())
    .min(rest.find("#").unwrap_or(rest.length()))
  let location = rest[:end]
  let raw = if location.has_prefix("//") {
    let tail = location[2:]
    guard tail.find("/") is Some(slash) else {
      raise FileTransferError(3, "URL rejected: Bad file:// URL")
    }
    let host = tail[:slash].to_lower()
    guard host is ("" | "localhost" | "127.0.0.1") else {
      raise FileTransferError(3, "URL rejected: Bad file:// URL")
    }
    tail[slash:]
  } else {
    guard location.has_prefix("/") else {
      raise FileTransferError(
        3, "URL rejected: Port number was not a decimal number between 0 and 65535",
      )
    }
    location
  }
  if raw.iter().any(c => c <= ' ' || c == '\u007f') {
    raise FileTransferError(
      3, "URL rejected: Malformed input to a URL function",
    )
  }
  let path = @netops.percent_decode(raw.to_owned())
  guard !path.contains("\u0000") else {
    raise FileTransferError(3, "URL using bad/illegal format or missing URL")
  }
  if @async.platform is Windows &&
    path.length() >= 3 &&
    path[0] == '/' &&
    path[2] == ':' {
    path[1:].to_owned()
  } else {
    path
  }
}

///|
async fn upload_local(source : &@io.Reader, destination : String) -> Unit {
  let out = @fsops.open_output(destination, CreateOrTruncate) catch {
    _ =>
      raise FileTransferError(23, "cannot open " + destination + " for writing")
  }
  defer out.close()
  while source.read_some(max_len=65536) is Some(bytes) {
    out.write(bytes)
  }
}

///|
pub async fn transfer_file(
  url : String,
  output : TransferOutput,
  head~ : Bool,
  upload_file~ : String?,
) -> Unit {
  let path = local_path(url)
  if upload_file is Some(source) {
    if source == "-" {
      upload_local(@stdio.stdin, path)
    } else {
      let input = @fs.open(source, mode=ReadOnly) catch {
        _ =>
          raise FileTransferError(
            26, "Failed to open/read local data from file/application",
          )
      }
      defer input.close()
      let destination = if path.has_suffix("/") {
        path + @fsops.basename(source)
      } else {
        path
      }
      upload_local(input, destination)
    }
    return
  }
  let missing = FileTransferError(37, "Could not open file " + path)
  let kind = @fs.kind(path, follow_symlink=true) catch { _ => raise missing }
  let sink = TransferSink::new(output, 200, None)
  errdefer @async.protect_from_cancel(() => sink.cleanup_after_error())
  sink.with_scope(() => {
    if head {
      let headers = StringBuilder()
      if kind is Regular {
        let input = @fs.open(path, mode=ReadOnly) catch { _ => raise missing }
        defer input.close()
        let size = input.size()
        headers.write_string(
          "Content-Length: \{size}\r\nAccept-ranges: bytes\r\n",
        )
      }
      let timestamp = @fsops.read_file_timestamp(path, ModificationTime)
      let date = @time_zone.load(utc=true).at_unix(timestamp.seconds)
      headers.write_string(
        "Last-Modified: " +
        @time_zone.format(date, "%a, %d %b %Y %H:%M:%S GMT") +
        "\r\n\r\n",
      )
      sink.start(None, 0L)
      sink.write(@utf8.encode(headers.to_string()))
    } else if kind is Directory {
      let names = @fs.readdir(path, include_hidden=true) catch {
        _ => raise missing
      }
      sink.start(None, 0L)
      for name in names {
        sink.write(@utf8.encode(name + "\n"))
      }
    } else {
      let input = @fs.open(path, mode=ReadOnly) catch { _ => raise missing }
      defer input.close()
      // Delay output creation until the first input read has succeeded.
      let first = input.read_some(max_len=65536) catch { _ => raise missing }
      sink.start(None, 0L)
      if first is Some(bytes) {
        sink.write(bytes)
        while input.read_some(max_len=65536) is Some(chunk) {
          sink.write(chunk)
        }
      }
    }
    sink.flush()
  })
}
