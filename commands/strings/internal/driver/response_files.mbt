///|
fn response_words(bytes : Bytes) -> Array[String] raise Failure {
  let text = @utf8.decode(bytes, ignore_bom=false) catch {
    _ => raise Failure("error: @-file arguments require UTF-8")
  }
  let mut input = text[:]
  let words = []
  for ;; {
    input = input.trim_start(chars=" \t\n\r\u000b\u000c")
    guard !input.is_empty() else { break }
    let word = StringBuilder()
    let mut quote : Char? = None
    while input is [ch, .. rest] {
      input = rest
      match ch {
        ' ' | '\t'..<='\r' if quote is None => break
        '\'' | '"' if quote == Some(ch) => quote = None
        '\'' | '"' if quote is None => quote = Some(ch)
        '\\' if quote != Some('\'') =>
          match input {
            [] => ()
            ['\n', .. tail] => input = tail
            [next, .. tail] if quote is None || next is ('$' | '`' | '"' | '\\') => {
              word.write_char(next)
              input = tail
            }
            _ => word.write_char('\\')
          }
        _ => word.write_char(ch)
      }
    }
    words.push(word.to_string())
  }
  words
}

///|
async fn response_contents(path : StringView) -> Bytes? {
  guard !path.is_empty() else { return None }
  try {
    match @fs.kind(path) {
      Directory => raise Failure("error: @-file refers to a directory")
      Regular | CharDevice | BlockDevice => ()
      _ => return None
    }
    let file = @fs.open(path, mode=ReadOnly)
    defer file.close()
    if file.kind() is Directory {
      raise Failure("error: @-file refers to a directory")
    }
    // Binutils uses the initial length and stops parsing at the first NUL.
    // A procfs file can report zero while still yielding data when read.
    let length = file.size()
    let reader = file.at(0)
    let contents = @buffer.Buffer()
    while contents.length().to_int64() < length && reader.read() is Some(chunk) {
      let remaining = length - contents.length().to_int64()
      let part = chunk[:remaining.min(chunk.length().to_int64()).to_int()]
      if part.find(b"\x00") is Some(end) {
        contents.write_bytesview(part[:end])
        break
      }
      contents.write_bytesview(part)
    }
    Some(contents.to_bytes())
  } catch {
    @os_error.OsError(_, ..)
    | @io.ReaderError::TransportError(@os_error.OsError(_, ..), ..) => None
    err => raise err
  }
}

///|
async fn expand_response_files(args : ArrayView[String]) -> ArrayView[String] {
  guard args.any(arg => arg.has_prefix("@")) else { return args }
  let pending = args.rev_iter().collect()
  let expanded = []
  let mut attempts = 0
  while pending.pop() is Some(arg) {
    if arg.has_prefix("@") {
      attempts += 1
      guard attempts < 2000 else {
        raise Failure("error: too many @-files encountered")
      }
      if response_contents(arg[1:]) is Some(bytes) {
        for word in response_words(bytes).rev_iter() {
          pending.push(word)
        }
        continue
      }
    }
    expanded.push(arg)
  }
  expanded[:]
}
