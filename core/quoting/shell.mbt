///|
priv enum ShellQuote {
  Plain
  Single
  Double
}

///|
fn shell_quote_style(
  value : String,
  profile : @textwidth.Profile,
  escape~ : Bool,
  force~ : Bool = false,
  colon~ : Bool = false,
) -> ShellQuote {
  let mut required = force ||
    value.is_empty() ||
    value == "{" ||
    value == "}" ||
    value.has_prefix("#") ||
    value.has_prefix("~")
  let mut double_compatible = true
  let mut apostrophe = false
  for c in value {
    if c == '\'' {
      apostrophe = true
      required = true
    } else if c == ' ' || (colon && c == ':') {
      required = true
    } else if "\n\r\t?!\"$&()*;<=>[^\u0060|\\".contains(c.to_string()) {
      double_compatible = false
      required = true
    } else if !printable(c, profile) {
      double_compatible = false
      if escape {
        required = true
      }
    } else if c is ('#' | '~' | '{' | '}') {
      double_compatible = false
    }
  }
  if !required {
    Plain
  } else if apostrophe && double_compatible {
    Double
  } else {
    Single
  }
}

///|
fn printable(c : Char, profile : @textwidth.Profile) -> Bool {
  if profile is Utf8 {
    c.is_printable()
  } else {
    c >= ' ' && c <= '~'
  }
}

///|
pub fn shell_word(value : String) -> String {
  match shell_quote_style(value, @textwidth.current(), escape=false) {
    Plain => value
    Double => "\"" + value + "\""
    Single => "'" + value.replace_all(old="'", new="'\\''") + "'"
  }
}

///|
fn write_escape(
  out : StringBuilder,
  c : Char,
  byte_value~ : Bool = false,
) -> Unit {
  match c {
    '\\' => out.write_string("\\\\")
    '"' => out.write_string("\\\"")
    '\n' => out.write_string("\\n")
    '\t' => out.write_string("\\t")
    '\r' => out.write_string("\\r")
    '\u0007' => out.write_string("\\a")
    '\u0008' => out.write_string("\\b")
    '\u000b' => out.write_string("\\v")
    '\u000c' => out.write_string("\\f")
    _ => {
      let bytes = if byte_value {
        Bytes::from_array([c.to_int().to_byte()])
      } else {
        @utf8.encode(c.to_string())
      }
      for byte in bytes {
        let n = byte.to_int()
        out.write_char('\\')
        out.write_char((48 + n / 64).unsafe_to_char())
        out.write_char((48 + n / 8 % 8).unsafe_to_char())
        out.write_char((48 + n % 8).unsafe_to_char())
      }
    }
  }
}

///|
pub fn c_name(
  value : String,
  profile~ : @textwidth.Profile = @textwidth.current(),
) -> String {
  if !value.is_empty() &&
    value
    .iter()
    .all(c => printable(c, profile) && c != ' ' && c != '\\' && c != '"') {
    return value
  }
  let out = StringBuilder()
  out.write_char('"')
  for c in value {
    if printable(c, profile) && c != '\\' && c != '"' {
      out.write_char(c)
    } else {
      write_escape(out, c)
    }
  }
  out.write_char('"')
  out.to_string()
}

///|
pub fn shell_name(
  value : String,
  profile~ : @textwidth.Profile = @textwidth.current(),
  force~ : Bool = false,
  colon~ : Bool = false,
) -> String {
  shell_escaped(value, profile, byte_value=false, force~, colon~)
}

///|
/// GNU C-profile shell-escape quoting of arbitrary bytes.
pub fn shell_escape(
  bytes : BytesView,
  force~ : Bool = false,
  colon~ : Bool = false,
) -> String {
  shell_escaped(@bytere.text(bytes), CBytes, byte_value=true, force~, colon~)
}

///|
fn shell_escaped(
  value : String,
  profile : @textwidth.Profile,
  byte_value~ : Bool,
  force~ : Bool,
  colon~ : Bool,
) -> String {
  match shell_quote_style(value, profile, escape=true, force~, colon~) {
    Plain => return value
    Double => return "\"" + value + "\""
    Single => ()
  }
  let out = StringBuilder()
  out.write_char('\'')
  let mut escaped = false
  for c in value {
    if !printable(c, profile) {
      if !escaped {
        out.write_string("'$'")
        escaped = true
      }
      write_escape(out, c, byte_value~)
    } else if c == '\'' {
      out.write_string("'\\''")
      escaped = false
    } else {
      if escaped {
        out.write_string("''")
        escaped = false
      }
      out.write_char(c)
    }
  }
  out.write_char('\'')
  out.to_string()
}
