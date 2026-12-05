///|
pub enum Glob {
  Bytes(@bytere.Pattern)
  Scalars(@bytere.Utf8Pattern)
  Components(Array[Glob])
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
    } else if chars[i] == '[' &&
      chars.get(i + 1) is Some(':' | '.' | '=' as marker) {
      i += 2
      while i + 1 < chars.length() &&
            !(chars[i] == marker && chars[i + 1] == ']') {
        i += 1
      }
      i += 1
    }
    i += 1
  }
  None
}

///|
/// Match a whole filesystem name or path. Wildcards cross separators by default.
pub fn Glob::compile(
  pattern : String,
  insensitive~ : Bool = false,
  match_slash~ : Bool = true,
) -> Glob {
  match @textwidth.current() {
    Utf8 => compile_glob(pattern, scalars=true, insensitive~, match_slash~)
    CBytes =>
      compile_glob(
        @bytere.argument(pattern),
        scalars=false,
        insensitive~,
        match_slash~,
      )
  }
}

///|
/// Compile a pattern from a file, preserving bytes outside the current encoding.
pub fn Glob::from_bytes(
  pattern : BytesView,
  insensitive~ : Bool = false,
  match_slash~ : Bool = true,
) -> Glob {
  if @textwidth.current() is Utf8 {
    try @utf8.decode(pattern, ignore_bom=false) catch {
      _ => ()
    } noraise {
      text =>
        return compile_glob(text, scalars=true, insensitive~, match_slash~)
    }
  }
  compile_glob(@bytere.text(pattern), scalars=false, insensitive~, match_slash~)
}

///|
fn compile_glob(
  pattern : String,
  scalars~ : Bool,
  insensitive~ : Bool,
  match_slash~ : Bool,
) -> Glob {
  let chars : Array[Char] = pattern.iter().collect()
  let components : Array[Glob] = []
  let mut out = StringBuilder()
  let mut i = 0
  while i < chars.length() {
    if !match_slash &&
      (chars[i] == '/' || (chars[i] == '\\' && chars.get(i + 1) == Some('/'))) {
      components.push(compile_segment(out.to_string(), scalars~, insensitive~))
      out = StringBuilder()
      i += if chars[i] == '/' { 1 } else { 2 }
      continue
    }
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
  let last = compile_segment(out.to_string(), scalars~, insensitive~)
  if match_slash {
    return last
  }
  components.push(last)
  Components(components)
}

///|
fn compile_segment(
  source : String,
  scalars~ : Bool,
  insensitive~ : Bool,
) -> Glob {
  try {
    if scalars {
      Scalars(
        @bytere.compile_utf8(
          [source],
          fixed=false,
          extended=true,
          ignore_case=insensitive,
        ),
      )
    } else {
      Bytes(@bytere.compile(source, extended=true, ignore_case=insensitive))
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
    Components(patterns) => {
      let parts = path.split("/")
      for pattern in patterns {
        guard parts.next() is Some(part) && pattern.matches(part.to_owned()) else {
          return false
        }
      }
      parts.next() is None
    }
    Never => false
  }
}
