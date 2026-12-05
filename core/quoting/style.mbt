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
  for i = 0; i < name.length(); {
    let byte = name[i]
    let (printable, length) = printable_unit(profile, name, i)
    let unit = name[i:i + length]
    if !printable {
      for b in unit {
        escape_byte(out, b, pad_null=name.get(i + 1) is Some(b'0'..<=b'9'))
      }
    } else {
      if unit == closing ||
        (length == 1 && (byte == b'\\' || extra.contains(byte))) {
        out.write_byte(b'\\')
      }
      out.write_bytesview(unit)
    }
    continue i + length
  }
  out.write_bytesview(closing)
  out.to_bytes()
}

///|
fn shell_bytes(
  name : BytesView,
  profile : @textwidth.Profile,
  extra : Set[Byte],
  always~ : Bool,
  escape~ : Bool,
  pad_null~ : Bool = false,
) -> Bytes {
  let mut required = always || name.is_empty()
  let mut apostrophe = false
  let mut double_compatible = true
  for i = 0; i < name.length(); {
    let byte = name[i]
    let (printable, length) = printable_unit(profile, name, i)
    if !printable {
      required = required || escape || byte is (b'\t' | b'\n' | b'\r')
      double_compatible = false
    } else {
      match byte {
        b'\'' => {
          required = true
          apostrophe = true
        }
        b' ' => required = true
        b'#' | b'~' =>
          if i == 0 {
            required = true
          } else {
            double_compatible = false
          }
        b'{' | b'}' =>
          if name.length() == 1 {
            required = true
          } else {
            double_compatible = false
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
        | b'\\' => {
          required = true
          double_compatible = false
        }
        _ => ()
      }
    }
    if length == 1 && extra.contains(byte) {
      required = true
    }
    continue i + length
  }
  guard required else { return name.to_owned() }
  if apostrophe && double_compatible {
    return escaped_name(
      name,
      profile,
      if always {
        extra
      } else {
        Set([])
      },
      b"\"",
      b"\"",
    )
  }
  let out = @buffer.Buffer(capacity=name.length() + 2)
  out.write_byte(b'\'')
  let mut escaped = false
  for i = 0; i < name.length(); {
    let (printable, length) = printable_unit(profile, name, i)
    let unit = name[i:i + length]
    if escape && !printable {
      if !escaped {
        out.write_bytesview(b"'$'")
        escaped = true
      }
      for byte in unit {
        escape_byte(out, byte, pad_null~)
      }
    } else if name[i] == b'\'' {
      out.write_bytesview(b"'\\''")
      escaped = false
    } else {
      if escaped {
        out.write_bytesview(b"''")
        escaped = false
      }
      out.write_bytesview(unit)
    }
    continue i + length
  }
  out.write_byte(b'\'')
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
    Shell | ShellAlways | ShellEscape | ShellEscapeAlways =>
      shell_bytes(
        name,
        profile,
        extra,
        always=self is (ShellAlways | ShellEscapeAlways),
        escape=self is (ShellEscape | ShellEscapeAlways),
      )
    CMaybe => {
      for i = 0; i < name.length(); {
        let (printable, length) = printable_unit(profile, name, i)
        let byte = name[i]
        if !printable ||
          byte == b'"' ||
          (length == 1 && byte != b'\\' && extra.contains(byte)) {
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
