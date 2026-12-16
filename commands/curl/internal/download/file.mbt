///|
pub(all) suberror FileTransferError {
  FileTransferError(Int32, String)
}

///|
fn local_url_path(url : String) -> StringView raise FileTransferError {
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
  raw
}

///|
fn local_path(
  url : String,
  path_as_is~ : Bool,
) -> String raise FileTransferError {
  let raw = local_url_path(url).to_owned()
  let path = @netops.percent_decode(
    if path_as_is {
      raw
    } else {
      @netops.remove_dot_segments(raw, encoded_dots=true)
    },
  )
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
async fn check_local_output(source : String, destination : String) -> Unit {
  let same = try {
    guard @fsops.output_identity(destination) is Some(output) else { return }
    if source == "-" {
      @terminal.stdin_identity() == Some(output)
    } else {
      guard @sync_fs.identity(source) is Some(input) else {
        raise Failure::Failure("file identity unavailable")
      }
      input == output
    }
  } catch {
    _ =>
      raise FileTransferError(23, "Cannot verify local input and output files")
  }
  if same {
    raise FileTransferError(23, "Local input and output are the same file")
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
  show_headers? : Bool,
  max_file_size~ : Int64 = 0L,
  receive_header? : async (Bytes) -> Unit,
  observer? : async (TransferEvent) -> Unit,
  range? : ByteRange,
  path_as_is~ : Bool = false,
  upload_file~ : String?,
) -> Unit {
  let counter = BodySize::new(max_file_size)
  let path = local_path(url, path_as_is~)
  if upload_file is Some(source) {
    if source == "-" {
      check_local_output(source, path)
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
      check_local_output(source, destination)
      upload_local(input, destination)
    }
    return
  }
  let missing = FileTransferError(37, "Could not open file " + path)
  let kind = @fs.kind(path, follow_symlink=true) catch { _ => raise missing }
  // Numbered output exclusively creates a new entry, even on a name collision.
  if output is FileOutput(path=destination, mode~, ..) && mode != Numbered {
    check_local_output(path, destination)
  }
  let sink = TransferSink::new(output, 200, None, observer?)
  errdefer @async.protect_from_cancel(() => sink.cleanup_after_error())
  sink.with_scope(() => {
    let include_headers = show_headers.unwrap_or(head) &&
      !(output is DiscardOutput)
    if include_headers || receive_header is Some(_) {
      async fn header(text : String) -> Unit {
        let raw = @utf8.encode(text)
        if receive_header is Some(receive) {
          receive(raw)
        }
        if include_headers {
          sink.write_header(raw, observer)
        }
      }
      if kind is Regular {
        let input = @fs.open(path, mode=ReadOnly) catch { _ => raise missing }
        defer input.close()
        let size = input.size()
        header("Content-Length: \{size}\r\n")
        header("Accept-ranges: bytes\r\n")
      }
      let timestamp = @fsops.read_file_timestamp(path, ModificationTime)
      let date = @time_zone.load(utc=true).at_unix(timestamp.seconds)
      header(
        "Last-Modified: " +
        @time_zone.format(date, "%a, %d %b %Y %H:%M:%S GMT") +
        "\r\n",
      )
      header("\r\n")
    }
    if !head && kind is Directory {
      let mut remaining = if range is Some(range) {
        let size = if range.selection is Suffix(_) {
          @fs.file_size(path)
        } else {
          0L
        }
        range.file_span(size, directory=true).1
      } else {
        None
      }
      let names = @fs.readdir(path, include_hidden=true, sort=false) catch {
        _ => raise missing
      }
      for name in names {
        if name.has_prefix(".") {
          continue
        }
        let entry = @utf8.encode(name + "\n")
        let name_length = entry.length() - 1
        match remaining {
          Some(n) if n <= entry.length().to_int64() => {
            counter.write(
              entry[:n.to_int()].to_owned(),
              sink,
              observer,
              0L,
              opening_bytes=name_length,
            )
            break
          }
          Some(n) => remaining = Some(n - entry.length().to_int64())
          None => ()
        }
        counter.write(entry, sink, observer, 0L, opening_bytes=name_length)
      }
    } else if !head {
      let input = @fs.open(path, mode=ReadOnly) catch { _ => raise missing }
      defer input.close()
      let (start, limit) = if range is Some(range) {
        let size = input.size()
        let (start, count) = range.file_span(size, directory=false)
        // A zero stat size can also describe a readable special file.
        (
          start,
          count.unwrap_or(
            if size > 0L {
              size - start
            } else {
              @int64.MAX_VALUE
            },
          ),
        )
      } else {
        (0L, @int64.MAX_VALUE)
      }
      let buffer = if start == 0L {
        None
      } else {
        Some(FixedArray::make(65536, b'\x00'))
      }
      for position = start, left = limit; left > 0L; {
        let len = left.min(65536L).to_int()
        let chunk = try {
          match buffer {
            None => input.read_some(max_len=len)
            Some(buffer) => {
              let n = input.read_at(buffer, position~, len~)
              if n == 0 {
                None
              } else {
                Some(buffer.unsafe_reinterpret_as_bytes()[:n].to_owned())
              }
            }
          }
        } catch {
          _ => raise missing
        }
        guard chunk is Some(bytes) else { break }
        counter.write(bytes, sink, observer, 0L)
        let n = bytes.length().to_int64()
        continue position + n, left - n
      }
    }
    // A successful empty transfer also creates its named output.
    sink.start(observer, 0L)
    sink.flush()
    if observer is Some(report) {
      report(Completed(received=counter.received, content_length=None))
    }
  })
}
