///|
priv suberror VariableError {
  VariableError(String)
  VariableSyntax
  VariableRead(String?)
  VariableTooLarge
}

///|
const MAX_EXPANSION = 10000000

///|
fn variable_char(c : Byte) -> Bool {
  c is (b'a'..<=b'z' | b'A'..<=b'Z' | b'0'..<=b'9' | b'_')
}

///|
fn range_number(
  text : Bytes,
  start : Int32,
) -> (Int64, Int32) raise VariableError {
  let mut value = 0L
  let mut i = start
  while i < text.length() && text[i] >= b'0' && text[i] <= b'9' {
    let digit = (text[i].to_int() - 48).to_int64()
    guard value <= (@int64.MAX_VALUE - digit) / 10L else {
      raise VariableSyntax
    }
    value = value * 10L + digit
    i += 1
  }
  guard i > start else { raise VariableSyntax }
  (value, i)
}

///|
async fn read_variable(path : String, first : Int64, last : Int64) -> Bytes {
  let file = if path == "-" {
    None
  } else {
    Some(@fs.open(path, mode=ReadOnly)) catch {
      @os_error.OSError(code, ..) as err => {
        let prefix = "Failed to open " + path
        let detail = if err.is_ENOENT() {
          prefix + ": No such file or directory"
        } else if err.is_ENOTDIR() {
          prefix + ": Not a directory"
        } else if err.is_EACCES() {
          prefix + ": Permission denied"
        } else {
          @os_error.OSError(code, context=prefix).to_string()
        }
        raise VariableRead(Some(detail))
      }
      error => raise error
    }
  }
  defer (if file is Some(f) { f.close() })
  let reader : &@io.Reader = match file {
    Some(f) => (f : &@io.Reader)
    None => (@stdio.stdin : &@io.Reader)
  }
  try {
    if first == 0L && last == @int64.MAX_VALUE {
      return reader.read_all().binary()
    }
    // curl's stdin range consumes whole 4096-byte blocks, leaving later blocks for subsequent options.
    let buffer = FixedArray::make(4096, b'\x00')
    let out = @buffer.Buffer()
    let mut offset = if file is Some(_) { first } else { 0L }
    while offset <= last {
      let mut size = 0
      while size < buffer.length() {
        let n = if first > 0L && file is Some(f) {
          f.read_at(
            buffer,
            position=offset + size.to_int64(),
            offset=size,
            len=buffer.length() - size,
          )
        } else {
          reader.read(buffer, offset=size, max_len=buffer.length() - size)
        }
        if n == 0 {
          break
        }
        size += n
      }
      if size == 0 {
        break
      }
      let lo = (first - offset).clamp(min=0L, max=size.to_int64()).to_int()
      let hi = (last - offset).min(size.to_int64() - 1L).to_int() + 1
      if hi > lo {
        out.write_bytesview(buffer.unsafe_reinterpret_as_bytes()[lo:hi])
      }
      if size < buffer.length() || last - offset < size.to_int64() {
        break
      }
      offset += size.to_int64()
    }
    out.to_bytes()
  } catch {
    @os_error.OSError(_, ..) => raise VariableRead(None)
    err => raise err
  }
}

///|
async fn define_variable(
  raw : Bytes,
  vars : Map[String, Bytes],
  warn : async (String) -> Unit,
) -> Unit {
  let imported = raw.get(0) == Some(b'%')
  let start = if imported { 1 } else { 0 }
  let mut i = start
  while i < raw.length() && variable_char(raw[i]) {
    i += 1
  }
  let length = i - start
  if length == 0 || length >= 128 {
    warn("Bad variable name length (\{length}), skipping")
    return
  }
  let name = @utf8.decode(raw[start:i])
  let env = if imported { @env.get_env_var(name) } else { None }
  if imported && i == raw.length() && env is None {
    raise VariableError("Variable '" + name + "' import fail, not set")
  }
  let mut first = 0L
  let mut last = @int64.MAX_VALUE
  if raw.get(i) == Some(b'[') && raw.get(i + 1) is Some(b'0'..<=b'9') {
    let (low, next) = range_number(raw, i + 1)
    guard raw.get(next) == Some(b'-') else { raise VariableSyntax }
    first = low
    i = next + 1
    if raw.get(i) != Some(b']') {
      let (high, next) = range_number(raw, i)
      last = high
      i = next
    }
    guard raw.get(i) == Some(b']') && first <= last else {
      raise VariableSyntax
    }
    i += 1
  }
  vars[name] = if env is Some(value) {
    @utf8.encode(value)
  } else {
    match raw.get(i) {
      Some(b'=') => {
        let value = raw[i + 1:]
        let size = value.length().to_int64()
        let lo = first.min(size).to_int()
        let hi = if last >= size { value.length() } else { last.to_int() + 1 }
        value[lo:hi].to_owned()
      }
      Some(b'@') => read_variable(variable_text(raw[i + 1:]), first, last)
      _ => {
        warn(
          "Bad --variable syntax, skipping: " +
          @utf8.decode_lossy(raw, ignore_bom=false),
        )
        return
      }
    }
  }
}

///|
fn variable_text(value : BytesView) -> String raise VariableError {
  @utf8.decode(value, ignore_bom=false) catch {
    _ => raise VariableError("variable contains non-UTF-8 bytes")
  }
}

///|
fn json_escape(bytes : Bytes) -> Bytes {
  let out = @buffer.Buffer(capacity=bytes.length())
  let digits = b"0123456789abcdef"
  for byte in bytes {
    match byte {
      b'\\' => out.write_bytesview(b"\\\\")
      b'"' => out.write_bytesview(b"\\\"")
      b'\x08' => out.write_bytesview(b"\\b")
      b'\x0c' => out.write_bytesview(b"\\f")
      b'\n' => out.write_bytesview(b"\\n")
      b'\r' => out.write_bytesview(b"\\r")
      b'\t' => out.write_bytesview(b"\\t")
      byte if byte < b' ' => {
        out.write_bytesview(b"\\u00")
        out.write_byte(digits[byte.to_int() >> 4])
        out.write_byte(digits[byte.to_int() & 15])
      }
      byte => out.write_byte(byte)
    }
  }
  out.to_bytes()
}

///|
fn variable_base64_decode(bytes : Bytes) -> Bytes {
  if bytes.is_empty() {
    return b""
  }
  let end = bytes.find(b"\x00").unwrap_or(bytes.length())
  if end == 0 || end % 4 != 0 {
    return b"[64dec-fail]"
  }
  let alphabet = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  let input = bytes[:end]
  let padding = if input[end - 1] != b'=' {
    0
  } else if input[end - 2] == b'=' {
    2
  } else {
    1
  }
  // libcurl ignores the unused bits in the final sextet; core/base64 validates them.
  let text = if padding > 0 {
    let last = end - padding - 1
    guard alphabet.find(input[last:last + 1]) is Some(value) else {
      return b"[64dec-fail]"
    }
    let masked = value & (if padding == 2 { 48 } else { 60 })
    @utf8.decode_lossy(input[:last], ignore_bom=false) +
    alphabet[masked].to_char().to_string() +
    "=".repeat(padding)
  } else {
    @utf8.decode_lossy(input, ignore_bom=false)
  }
  @base64.decode(text) catch {
    _ => b"[64dec-fail]"
  }
}

///|
fn apply_functions(
  bytes : Bytes,
  functions : StringView,
) -> Bytes raise VariableError {
  let mut value = bytes
  for f in functions[1:].split(":") {
    if (f is ("url" | "json") && value.length() >= MAX_EXPANSION) ||
      (
        f == "b64" &&
        (value.length().to_int64() + 2L) / 3L * 4L >= MAX_EXPANSION.to_int64()
      ) {
      raise VariableTooLarge
    }
    value = match f {
      "trim" => {
        fn whitespace(b : Byte) -> Bool {
          b == b' ' || (b >= b'\x09' && b <= b'\x0d')
        }
        let mut lo = 0
        let mut hi = value.length()
        while lo < hi && whitespace(value[lo]) {
          lo += 1
        }
        while hi > lo && whitespace(value[hi - 1]) {
          hi -= 1
        }
        value[lo:hi].to_owned()
      }
      "url" => url_encode(value)
      "json" => json_escape(value)
      "b64" => @utf8.encode(@base64.encode(value))
      "64dec" => variable_base64_decode(value)
      _ =>
        raise VariableError(
          "unknown variable function in '" + functions.to_owned() + "'",
        )
    }
    if value.length() >= MAX_EXPANSION {
      raise VariableTooLarge
    }
  }
  value
}

///|
async fn expand_variables(
  raw : String,
  vars : Map[String, Bytes],
  warn : async (String) -> Unit,
) -> Bytes {
  let out = @buffer.Buffer()
  fn append(bytes : BytesView) -> Unit raise VariableError {
    guard bytes.length() < MAX_EXPANSION - out.length() else {
      raise VariableTooLarge
    }
    out.write_bytesview(bytes)
  }
  let mut replaced = false
  let mut start = 0
  while start < raw.length() && raw[start:].find("{{") is Some(offset) {
    let open = start + offset
    if open > start && raw[open - 1] == '\\' {
      append(@utf8.encode(raw[start:open - 1]))
      append(b"{{")
      start = open + 2
      continue
    }
    guard raw[open + 2:].find("}}") is Some(end) else {
      warn("missing close '}}' in '" + raw + "'")
      break
    }
    let close = open + 4 + end
    let token = raw[open + 2:close - 2]
    let colon = token.find(":").unwrap_or(token.length())
    let name = token[:colon]
    let encoded_name = @utf8.encode(name)
    append(@utf8.encode(raw[start:open]))
    if encoded_name.is_empty() || encoded_name.length() >= 128 {
      warn("bad variable name length '" + raw + "'")
      append(@utf8.encode(raw[open:close]))
    } else if !encoded_name.iter().all(variable_char) {
      warn("bad variable name: " + name.to_owned())
      append(@utf8.encode(raw[open:close]))
    } else {
      let value = vars.get(name.to_owned()).unwrap_or(b"")
      let value = if colon == token.length() {
        value
      } else {
        apply_functions(value, token[colon:])
      }
      if value.find(b"\x00") is Some(_) {
        raise VariableError("variable contains null byte")
      }
      append(value)
      replaced = true
    }
    start = close
  }
  if !replaced {
    return @utf8.encode(raw)
  }
  append(@utf8.encode(raw[start:]))
  out.to_bytes()
}
