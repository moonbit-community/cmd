///|
#derive(Eq)
pub(all) enum Style {
  Literal
  Shell
  ShellAlways
  ShellEscape
  ShellEscapeAlways
  CQuote
  CMaybe
  Escape
  Locale
  CLocale
}

///|
pub fn Style::parse(name : String) -> Style? {
  match name {
    "literal" => Some(Literal)
    "shell" => Some(Shell)
    "shell-always" => Some(ShellAlways)
    "shell-escape" => Some(ShellEscape)
    "shell-escape-always" => Some(ShellEscapeAlways)
    "c" => Some(CQuote)
    "c-maybe" => Some(CMaybe)
    "escape" => Some(Escape)
    "locale" => Some(Locale)
    "clocale" => Some(CLocale)
    _ => None
  }
}

///|
#inline
fn printable_unit(
  profile : @textwidth.Profile,
  name : BytesView,
  i : Int32,
) -> (Bool, Int32) {
  if name[i] < 128 || profile == CBytes {
    (name[i] is (b' '..<=b'~'), 1)
  } else {
    let (scalar, length) = profile.next(name, i)
    (scalar is Some(ch) && ch.is_printable(), length)
  }
}

///|
fn escape_byte(
  out : @buffer.Buffer,
  byte : Byte,
  pad_null~ : Bool = false,
) -> Unit {
  out.write_byte(b'\\')
  match byte {
    0 if !pad_null => out.write_byte(b'0')
    7 => out.write_byte(b'a')
    8 => out.write_byte(b'b')
    9 => out.write_byte(b't')
    10 => out.write_byte(b'n')
    11 => out.write_byte(b'v')
    12 => out.write_byte(b'f')
    13 => out.write_byte(b'r')
    _ => {
      let n = byte.to_int()
      out.write_byte((48 + (n >> 6)).to_byte())
      out.write_byte((48 + ((n >> 3) & 7)).to_byte())
      out.write_byte((48 + (n & 7)).to_byte())
    }
  }
}

///|
fn escaped_name(
  name : BytesView,
  profile : @textwidth.Profile,
  extra : Set[Byte],
  opening : Bytes,
  closing : Bytes,
) -> Bytes {
  let out = @buffer.Buffer(
    capacity=name.length() + opening.length() + closing.length(),
  )
  out.write_bytesview(opening)
  let has_extra = !extra.is_empty()
  let mut start = 0
  for i = 0; i < name.length(); {
    let (printable, length) = printable_unit(profile, name, i)
    let unit = name[i:i + length]
    if !printable {
      out.write_bytesview(name[start:i])
      let pad_null = name[i] == 0 && name.get(i + 1) is Some(b'0'..<=b'9')
      for byte in unit {
        escape_byte(out, byte, pad_null~)
      }
      start = i + length
    } else if unit == closing ||
      (
        length == 1 &&
        (name[i] == b'\\' || (has_extra && extra.contains(name[i])))
      ) {
      out.write_bytesview(name[start:i])
      out.write_byte(b'\\')
      start = i
    }
    continue i + length
  }
  out.write_bytesview(name[start:])
  out.write_bytesview(closing)
  out.to_bytes()
}

///|
/// Quote a filename while preserving arbitrary bytes in literal and shell output.
pub fn Style::quote(
  self : Style,
  name : BytesView,
  profile~ : @textwidth.Profile = @textwidth.current(),
  extra~ : Set[Byte] = Set([]),
) -> Bytes {
  match self {
    Literal => name.to_owned()
    Shell | ShellAlways | ShellEscape | ShellEscapeAlways => {
      let always = self is (ShellAlways | ShellEscapeAlways)
      let mode : ShellMode = if self is (Shell | ShellAlways) {
        Plain
      } else {
        Escaped
      }
      match render_shell(name, profile, extra, mode, always~) {
        Some(quoted) => quoted
        None => name.to_owned()
      }
    }
    CMaybe => {
      let has_extra = !extra.is_empty()
      for i = 0; i < name.length(); {
        let (printable, length) = printable_unit(profile, name, i)
        let byte = name[i]
        if !printable ||
          byte == b'"' ||
          (has_extra && length == 1 && byte != b'\\' && extra.contains(byte)) {
          return escaped_name(name, profile, Set([]), b"\"", b"\"")
        }
        continue i + length
      }
      name.to_owned()
    }
    Escape => escaped_name(name, profile, extra, b"", b"")
    Locale | CLocale if profile == Utf8 =>
      escaped_name(name, profile, extra, b"\xe2\x80\x98", b"\xe2\x80\x99")
    Locale => escaped_name(name, profile, extra, b"'", b"'")
    CQuote | CLocale => escaped_name(name, profile, extra, b"\"", b"\"")
  }
}

///|
pub fn c_name(
  value : String,
  profile~ : @textwidth.Profile = @textwidth.current(),
) -> String {
  let bytes = @utf8.encode(value)
  if !bytes.is_empty() {
    for i = 0; i < bytes.length(); {
      let (printable, length) = printable_unit(profile, bytes, i)
      if !printable || bytes[i] is (b' ' | b'\\' | b'"') {
        break
      }
      continue i + length
    } nobreak {
      return value
    }
  }
  @utf8.decode_lossy(Style::CQuote.quote(bytes, profile~))
}

///|
/// GNU locale quoting under the fixed C byte profile.
pub fn locale_quote(bytes : BytesView) -> String {
  @utf8.decode_lossy(Style::Locale.quote(bytes, profile=CBytes))
}

///|
pub fn locale_word(raw : String) -> String {
  @utf8.decode_lossy(Style::Locale.quote(@utf8.encode(raw)))
}
