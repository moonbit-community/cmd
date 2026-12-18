///|
/// Keep original headers, extensions and payloads byte-for-byte. Refuse
/// trailing archives instead of discarding data after an end marker.
fn archive_body(bytes : BytesView) -> BytesView raise {
  let mut end = 0
  @ustar.scan(bytes, block_numbers=true, record => {
    if record is ZeroBlock(block) {
      end = block * 512
    }
  })
  guard bytes[end:].iter().all(b => b == 0) else {
    raise TarUsage("Cannot edit an archive with data after the end marker")
  }
  bytes[:end]
}

///|
fn finish_archive(body : @buffer.Buffer, record_size : Int32) -> Bytes raise {
  let size = (body.length() + 1024 + record_size - 1) /
    record_size *
    record_size
  guard size <= @archivefs.MAX_BYTES else {
    raise @archivefs.ArchiveError("archive size limit exceeded")
  }
  body.write_bytesview(Bytes::make(size - body.length(), b'\x00'))
  let result = body.to_bytes()
  ignore(@ustar.read(result))
  result
}

///|
async fn write_image(
  path : String,
  image : BytesView,
  parsed : @args.ParsedArgs,
  editing~ : Bool,
) -> Unit {
  if editing {
    @archivefs.replace_regular(path, image, backup?=backup_suffix(parsed))
  } else {
    @archivefs.write_archive(path, image)
  }
  if parsed.contains("verify") && @archivefs.read_archive(path)[:] != image {
    raise @archivefs.ArchiveError("verification failed: " + path)
  }
}

///|
fn backup_suffix(parsed : @args.ParsedArgs) -> String? raise {
  guard parsed.contains("backup") else { return None }
  match parsed.last_value("backup") {
    Some("none" | "off") => None
    None | Some("simple" | "never" | "existing" | "nil") => {
      let suffix = parsed.last_value("suffix").unwrap_or("~")
      guard suffix != "" && !suffix.contains("/") && !suffix.contains("\\") else {
        raise TarUsage("Invalid backup suffix")
      }
      Some(suffix)
    }
    _ => raise TarUsage("Only simple backup suffixes are available")
  }
}

///|
fn checkpoint(parsed : @args.ParsedArgs) -> Int32 raise {
  if parsed.last_value("totals") is Some(_) {
    raise TarUsage("Signal-triggered totals are unavailable")
  }
  for action in parsed.values("checkpoint-action") {
    guard action is ("echo" | "dot" | ".") || action.has_prefix("echo=") else {
      raise TarUsage("Unsupported checkpoint action: " + action)
    }
  }
  guard parsed.contains("checkpoint") || parsed.contains("checkpoint-action") else {
    return 0
  }
  guard number(parsed.last_value("checkpoint").unwrap_or("10")[:]) is Some(n) &&
    n > 0UL &&
    n <= 2147483647UL else {
    raise TarUsage("Invalid checkpoint interval")
  }
  n.to_int()
}

///|
async fn report_records(
  parsed : @args.ParsedArgs,
  interval : Int32,
  size : Int32,
  record_size : Int32,
  writing~ : Bool,
) -> Unit {
  if interval > 0 {
    let actions = parsed.values("checkpoint-action")
    if actions.is_empty() {
      actions.push("echo")
    }
    let records = (size + record_size - 1) / record_size
    for i = interval; i <= records; i = i + interval {
      for action in actions {
        if action is ("dot" | ".") {
          @stdio.stderr.text.write(".")
        } else {
          let text = if action == "echo" {
            (if writing { "Write" } else { "Read" }) + " checkpoint \{i}"
          } else {
            action[5:].to_owned().replace_all(old="%u", new=i.to_string())
          }
          @stdio.stderr.text.write("tar: " + text + "\n")
        }
      }
    }
  }
  if parsed.contains("totals") {
    let verb = if writing { "written" } else { "read" }
    @stdio.stderr.text.write("Total bytes \{verb}: \{size}\n")
  }
}
