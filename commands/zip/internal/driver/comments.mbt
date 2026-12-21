///|
// Info-ZIP reads comments in 256-byte chunks, including the newline.
async fn comment_line() -> Bytes? {
  let out = @buffer.Buffer()
  while out.length() < 256 {
    guard @stdio.stdin.peek() is Some(chunk) else { break }
    let block = chunk[:chunk.length().min(256 - out.length())]
    let newline = block.find(b"\n")
    let n = match newline {
      Some(i) => i + 1
      None => block.length()
    }
    out.write_bytesview(block[:n])
    @stdio.stdin.drop_exactly(n)
    if newline is Some(_) {
      break
    }
  }
  if out.length() == 0 {
    return None
  }
  let bytes = out.to_bytes()
  Some(bytes[:bytes.find(b"\x00").unwrap_or(bytes.length())].to_owned())
}

///|
async fn read_comments(
  archive : String,
  written : ArrayView[@encoding.StoredEntry],
  parsed : @args.ParsedArgs,
  quiet~ : Bool,
) -> (Array[Bytes], Bytes) {
  async fn prompt(text : String) -> Unit {
    if !quiet {
      message(archive, text)
    }
    // -@ has consumed stdin. The noninteractive CLI has no second input
    // stream for comments.
    if parsed.contains("names-stdin") {
      raise ZipFailure(9, "\n\nzip error: Interrupted (aborting)\n")
    }
  }
  let notes = []
  if parsed.contains("entry-comments") {
    for item in written {
      prompt("Enter comment for \{item.name}:\n")
      let line = comment_line().unwrap_or(b"")
      notes.push(line[:].strip_suffix(b"\n").unwrap_or(line[:]).to_owned())
    }
  }
  let comment = @buffer.Buffer()
  if parsed.contains("archive-comment") {
    let mut first = true
    prompt("enter new zip file comment (end with .):\n")
    while comment_line() is Some(line) && line != b".\n" {
      let text = line[:].strip_suffix(b"\n").unwrap_or(line[:])
      if !first {
        comment.write_bytesview(b"\r\n")
      }
      first = false
      comment.write_bytesview(text)
      if comment.length() > 65535 {
        raise @archivefs.ArchiveError("archive comment too long")
      }
    }
  }
  (notes, comment.to_bytes())
}
