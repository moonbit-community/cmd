///|
pub enum Glob {
  Bytes(@bytere.Pattern)
  Scalars(@bytere.Utf8Pattern)
  Never
}

///|
fn escape_glob_literal(out : StringBuilder, char : Char) -> Unit {
  if char
    is ('['
    | ']'
    | '('
    | ')'
    | '.'
    | '*'
    | '+'
    | '?'
    | '|'
    | '^'
    | '$'
    | '{'
    | '}'
    | '\\') {
    out.write_char('\\')
  }
  out.write_char(char)
}

///|
fn bracket_end(chars : Array[Char], start : Int32) -> Int32? {
  let mut i = start + 1
  if chars.get(i) is Some('!' | '^') {
    i += 1
  }
  if chars.get(i) == Some(']') {
    i += 1
  }
  while i < chars.length() {
    if chars[i] == ']' {
      return Some(i)
    }
    if chars[i] == '\\' {
      i += 1
    } else if chars[i] == '[' && chars.get(i + 1) == Some(':') {
      i += 2
      while i + 1 < chars.length() && !(chars[i] == ':' && chars[i + 1] == ']') {
        i += 1
      }
      i += 1
    }
    i += 1
  }
  None
}

///|
/// Match a whole filesystem name or path. A wildcard may cross a path separator.
pub fn Glob::compile(pattern : String, insensitive~ : Bool = false) -> Glob {
  let chars : Array[Char] = pattern.iter().collect()
  let out = StringBuilder()
  let mut i = 0
  while i < chars.length() {
    match chars[i] {
      '*' => {
        out.write_string(".*")
        while chars.get(i + 1) == Some('*') {
          i += 1
        }
      }
      '?' => out.write_char('.')
      '\\' => {
        guard chars.get(i + 1) is Some(ch) else { return Never }
        i += 1
        escape_glob_literal(out, ch)
      }
      '[' =>
        match bracket_end(chars, i) {
          None => escape_glob_literal(out, '[')
          Some(end) => {
            out.write_char('[')
            i += 1
            if chars[i] is ('!' | '^') {
              out.write_char('^')
              i += 1
            }
            while i <= end {
              out.write_char(chars[i])
              i += 1
            }
            continue
          }
        }
      ch => escape_glob_literal(out, ch)
    }
    i += 1
  }
  let source = out.to_string()
  try {
    match @textwidth.current() {
      CBytes =>
        Bytes(
          @bytere.compile(
            @bytere.argument(source),
            extended=true,
            ignore_case=insensitive,
          ),
        )
      Utf8 =>
        Scalars(
          @bytere.compile_utf8(
            [source],
            fixed=false,
            extended=true,
            ignore_case=insensitive,
          ),
        )
    }
  } catch {
    _ => Never
  }
}

///|
pub fn Glob::matches(self : Glob, path : String) -> Bool {
  match self {
    Bytes(pattern) =>
      pattern.find_span(@bytere.argument(path), whole=true) is Some(_)
    Scalars(pattern) =>
      pattern.find_span(@bytere.Utf8Record::new(@utf8.encode(path)), whole=true)
      is Some(_)
    Never => false
  }
}
