///|
priv suberror VariableError {
  VariableError(String)
}

///|
fn variable_char(c : Char) -> Bool {
  c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_')
}

///|
async fn define_variable(raw : String, vars : Map[String, Bytes]) -> Unit {
  let imported = raw.has_prefix("%")
  let text = raw[if imported { 1 } else { 0 }:]
  let end = text
    .find("=")
    .unwrap_or(text.length())
    .min(text.find("@").unwrap_or(text.length()))
  let key = text[:end]
  let bracket = key.find("[").unwrap_or(key.length())
  let name = key[:bracket].to_owned()
  if name.is_empty() || !name.iter().all(variable_char) {
    return
  }
  let range = if bracket < key.length() {
    guard key.has_suffix("]") &&
      key[bracket + 1:key.length() - 1].split_once("-") is Some((low, high)) else {
      raise ConfigOptionError(
        "--variable", "syntax error in --variable argument",
      )
    }
    fn bound(s : StringView) -> Int64 raise ConfigOptionError {
      guard !s.is_empty() && s.iter().all(c => c is ('0'..<='9')) else {
        raise ConfigOptionError(
          "--variable", "syntax error in --variable argument",
        )
      }
      @string.parse_int64(s) catch {
        _ => @int64.MAX_VALUE
      }
    }
    let first = bound(low)
    let last = if high.is_empty() { @int64.MAX_VALUE } else { bound(high) }
    guard first <= last else {
      raise ConfigOptionError(
        "--variable", "syntax error in --variable argument",
      )
    }
    Some((first, last))
  } else {
    None
  }
  let bytes = if imported && @env.get_env_var(name) is Some(env) {
    @utf8.encode(env)
  } else if end == text.length() {
    if imported {
      raise VariableError("Variable '" + name + "' import fail, not set")
    }
    return
  } else if text[end] == '=' {
    @utf8.encode(text[end + 1:])
  } else {
    let path = text[end + 1:]
    if path == "-" {
      @stdio.stdin.read_all().binary()
    } else {
      @fs.read_file(path).binary() catch {
        _ =>
          raise VariableError(
            "Failed to read variable from '" + path.to_owned() + "'",
          )
      }
    }
  }
  vars[name] = match range {
    Some((first, last)) => {
      let length = bytes.length().to_int64()
      let until = if last >= length { length } else { last + 1 }
      bytes[first.min(length).to_int():until.to_int()].to_owned()
    }
    None => bytes
  }
}

///|
fn expand_variables(
  raw : String,
  vars : Map[String, Bytes],
) -> String raise VariableError {
  let out = StringBuilder()
  let mut start = 0
  while start < raw.length() && raw[start:].find("{{") is Some(offset) {
    let open = start + offset
    if open > start && raw[open - 1] == '\\' {
      out.write_stringview(raw[start:open - 1])
      out.write_string("{{")
      start = open + 2
      continue
    }
    guard raw[open + 2:].find("}}") is Some(end) else { break }
    out.write_stringview(raw[start:open])
    let token = raw[open + 2:open + 2 + end]
    let colon = token.find(":").unwrap_or(token.length())
    let name = token[:colon].to_owned()
    if name.is_empty() || !name.iter().all(variable_char) {
      out.write_stringview(raw[open:open + 4 + end])
      start = open + 4 + end
      continue
    }
    let mut bytes = vars.get(name).unwrap_or(b"")
    if colon < token.length() {
      for f in token[colon + 1:].replace_all(old=":", new=",").split(",") {
        bytes = match f {
          "trim" => {
            let mut lo = 0
            let mut hi = bytes.length()
            fn whitespace(c : Byte) -> Bool {
              c == b' ' || (c >= b'\x09' && c <= b'\x0d')
            }
            while lo < hi && whitespace(bytes[lo]) {
              lo += 1
            }
            while hi > lo && whitespace(bytes[hi - 1]) {
              hi -= 1
            }
            bytes[lo:hi].to_owned()
          }
          "url" => url_encode(bytes)
          "json" => {
            let quoted = Json::string(
              @utf8.decode_lossy(bytes, ignore_bom=false),
            ).stringify()
            @utf8.encode(quoted[1:quoted.length() - 1])
          }
          "b64" => @utf8.encode(@base64.encode(bytes))
          "64dec" =>
            @base64.decode(@utf8.decode_lossy(bytes, ignore_bom=false)) catch {
              _ => b"[64dec-fail]"
            }
          _ =>
            raise VariableError(
              "unknown variable function in '" + token[colon:].to_owned() + "'",
            )
        }
      }
    }
    if bytes.find(b"\x00") is Some(_) {
      raise VariableError("variable contains null byte")
    }
    out.write_string(
      @utf8.decode(bytes, ignore_bom=false) catch {
        _ => raise VariableError("variable contains non-UTF-8 bytes")
      },
    )
    start = open + 4 + end
  }
  out.write_stringview(raw[start:])
  out.to_string()
}
