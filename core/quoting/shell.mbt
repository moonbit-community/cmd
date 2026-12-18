///|
priv enum ShellQuotes {
  Bare
  Single
  Double
}

///|
priv enum ShellMode {
  Plain
  Escaped
  PaddedNul
}

///|
// An apostrophe favors double quotes only if the entire word permits them.
// Once a word needs quotes and cannot use double quotes, the decision is final.
fn choose_shell_quotes(
  name : BytesView,
  profile : @textwidth.Profile,
  extra : Set[Byte],
  always~ : Bool,
  escape~ : Bool,
) -> ShellQuotes {
  let mut quotes : ShellQuotes = if always || name.is_empty() {
    Single
  } else {
    Bare
  }
  let mut allow_double = true
  let has_extra = !extra.is_empty()
  for i = 0; i < name.length(); {
    let byte = name[i]
    let (printable, length) = printable_unit(profile, name, i)
    let required = if !printable {
      allow_double = false
      escape || byte is (b'\t' | b'\n' | b'\r')
    } else {
      match byte {
        b'\'' => {
          quotes = Double
          true
        }
        b' ' => true
        b'#' | b'~' if i == 0 => true
        b'{' | b'}' if name.length() == 1 => true
        b'#' | b'~' | b'{' | b'}' => {
          allow_double = false
          false
        }
        b'!'
        | b'"'
        | b'$'
        | b'&'
        | b'('
        | b')'
        | b'*'
        | b';'
        | b'<'
        | b'='
        | b'>'
        | b'['
        | b'^'
        | b'\x60'
        | b'|'
        | b'?'
        | b'\\' => return Single
        _ => false
      }
    }
    if quotes is Bare &&
      (required || (has_extra && length == 1 && extra.contains(byte))) {
      quotes = Single
    }
    if !allow_double && !(quotes is Bare) {
      return Single
    }
    continue i + length
  }
  quotes
}

///|
// None keeps the caller's original string or byte slice intact.
fn render_shell(
  name : BytesView,
  profile : @textwidth.Profile,
  extra : Set[Byte],
  mode : ShellMode,
  always~ : Bool,
) -> Bytes? {
  let escape = !(mode is Plain)
  match choose_shell_quotes(name, profile, extra, always~, escape~) {
    Bare => return None
    Double => {
      let escapes = if always { extra } else { Set([]) }
      return Some(escaped_name(name, profile, escapes, b"\"", b"\""))
    }
    Single => ()
  }
  let out = @buffer.Buffer(capacity=name.length() + 2)
  out.write_byte(b'\'')
  // None denotes an open $'...' group. Otherwise emit the borrowed span in one write.
  let mut start : Int32? = Some(0)
  for i = 0; i < name.length(); {
    let (printable, length) = if escape {
      printable_unit(profile, name, i)
    } else {
      (true, 1)
    }
    if !printable {
      if start is Some(offset) {
        out.write_bytesview(name[offset:i])
        out.write_bytesview(b"'$'")
        start = None
      }
      for byte in name[i:i + length] {
        escape_byte(out, byte, pad_null=mode is PaddedNul)
      }
    } else if name[i] == b'\'' {
      if start is Some(offset) {
        out.write_bytesview(name[offset:i])
      }
      out.write_bytesview(b"'\\''")
      start = Some(i + 1)
    } else if start is None {
      out.write_bytesview(b"''")
      start = Some(i)
    }
    continue i + length
  }
  if start is Some(offset) {
    out.write_bytesview(name[offset:])
  }
  out.write_byte(b'\'')
  Some(out.to_bytes())
}

///|
pub fn shell_word(value : String) -> String {
  let bytes = @utf8.encode(value)
  match
    render_shell(bytes, @textwidth.current(), Set([]), Plain, always=false) {
    None => value
    Some(quoted) => @utf8.decode_lossy(quoted)
  }
}

///|
pub fn shell_name(
  value : String,
  profile~ : @textwidth.Profile = @textwidth.current(),
  force~ : Bool = false,
  colon~ : Bool = false,
) -> String {
  let extra = if colon { Set([b':']) } else { Set([]) }
  match
    render_shell(@utf8.encode(value), profile, extra, Escaped, always=force) {
    None => value
    Some(quoted) => @utf8.decode_lossy(quoted)
  }
}

///|
/// GNU C-profile shell-escape quoting of arbitrary bytes.
pub fn shell_escape(
  bytes : BytesView,
  force~ : Bool = false,
  colon~ : Bool = false,
) -> String {
  let extra = if colon { Set([b':']) } else { Set([]) }
  match render_shell(bytes, CBytes, extra, PaddedNul, always=force) {
    None => @utf8.decode_lossy(bytes)
    Some(quoted) => @utf8.decode_lossy(quoted)
  }
}
