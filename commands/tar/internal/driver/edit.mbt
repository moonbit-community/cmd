///|
/// Keep original headers, extensions and payloads byte-for-byte. Refuse
/// trailing archives instead of discarding data after an end marker.
async fn archive_body(
  bytes : BytesView,
  entries? : Array[@ustar.Entry],
) -> BytesView {
  let mut end = 0
  let _ = @ustar.scan(Image(bytes), block_numbers=true, record => {
    if record is ZeroBlock(block) {
      end = block.to_int() * 512
    } else if entries is Some(items) && record is Selected(entry, _) {
      items.push(entry)
    }
  })
  guard bytes[end:].iter().all(b => b == 0) else {
    raise TarUsage("Cannot edit an archive with data after the end marker")
  }
  bytes[:end]
}

///|
async fn finish_archive(body : @buffer.Buffer, record_size : Int32) -> Bytes {
  let result = @ustar.finish(body, record_size)
  ignore(@ustar.scan(Image(result), _ => ()))
  result
}

///|
async fn Operation::write_image(
  self : Operation,
  path : String,
  image : BytesView,
  parsed : @args.ParsedArgs,
  backup : String?,
) -> Unit {
  if self != Create {
    @archivefs.replace_regular(path, image, backup?)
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
  size : Int64,
  record_size : Int32,
  writing~ : Bool,
) -> Unit {
  if interval > 0 {
    let actions = parsed.values("checkpoint-action")
    if actions.is_empty() {
      actions.push("echo")
    }
    let records = (size + record_size.to_int64() - 1L) / record_size.to_int64()
    for i = interval.to_int64(); i <= records; i = i + interval.to_int64() {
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

///|
async fn concatenate(
  path : String,
  parsed : @args.ParsedArgs,
  record_size : Int32,
) -> Bytes {
  guard !parsed.operands.is_empty() &&
    !parsed.contains("directory") &&
    !parsed.contains("files-from") else {
    raise TarUsage("Concatenation needs archive file operands")
  }
  let body = @buffer.Buffer()
  for file in [path, ..parsed.operands] {
    guard file != "-" else {
      raise TarUsage("Concatenation requires local archive files")
    }
    let input = archive_body(@archivefs.read_archive(file))
    guard body.length() + input.length() <= @archivefs.MAX_BYTES else {
      raise TarUsage("Archive size limit exceeded")
    }
    body.write_bytesview(input)
  }
  finish_archive(body, record_size)
}

///|
async fn delete_members(
  data : BytesView,
  records : ArrayView[@ustar.Record],
  record_size : Int32,
) -> Bytes {
  let data = archive_body(data)
  let body = @buffer.Buffer()
  let mut pos = 0
  for record in records {
    if record is Selected(entry, _) {
      body.write_bytesview(data[pos:entry.first_block.to_int() * 512])
      pos = entry.end_block.to_int() * 512
    }
  }
  body.write_bytesview(data[pos:])
  finish_archive(body, record_size)
}
