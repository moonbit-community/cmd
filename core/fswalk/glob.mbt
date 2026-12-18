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
fn bracket(chars : Array[Char], start : Int32) -> (String, Int32)? {
  let out = StringBuilder()
  out.write_char('[')
  let mut i = start + 1
  if chars.get(i) is Some('!' | '^') {
    out.write_char('^')
    i += 1
  }
  if chars.get(i) == Some(']') {
    out.write_char(']')
    i += 1
  }
  while i < chars.length() {
    match chars[i] {
      ']' => {
        out.write_char(']')
        return Some((out.to_string(), i + 1))
      }
      '\\' => {
        guard chars.get(i + 1) is Some(ch) else { return None }
        // Regex brackets treat backslashes literally. A single-character
        // collating element also quotes punctuation at a range endpoint.
        match ch {
          '[' | ']' | '^' | '-' => out.write_string("[.\{ch}.]")
          _ => out.write_char(ch)
        }
        i += 2
      }
      '[' if chars.get(i + 1) is Some(':' | '.' | '=' as marker) => {
        out.write_char('[')
        out.write_char(marker)
        i += 2
        while i + 1 < chars.length() &&
              !(chars[i] == marker && chars[i + 1] == ']') {
          out.write_char(chars[i])
          i += 1
        }
        guard i + 1 < chars.length() else { return None }
        out.write_char(marker)
        out.write_char(']')
        i += 2
      }
      ch => {
        out.write_char(ch)
        i += 1
      }
    }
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
        byte_string(pattern),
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
  compile_bytes(pattern, @textwidth.current(), insensitive~, match_slash~)
}

///|
fn compile_bytes(
  pattern : BytesView,
  profile : @textwidth.Profile,
  insensitive~ : Bool,
  match_slash~ : Bool,
) -> Glob {
  if profile is Utf8 {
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
  // A run of unmatched '[' must not rescan the rest of the pattern for each opener.
  let chars : Array[Char] = Array(capacity=pattern.length())
  let mut last_close = -1
  let mut quoted = false
  for ch in pattern {
    if ch == ']' && !quoted {
      last_close = chars.length()
    }
    quoted = ch == '\\' && !quoted
    chars.push(ch)
  }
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
      '[' if i < last_close =>
        match bracket(chars, i) {
          None => escape_glob_literal(out, '[')
          Some((source, next)) => {
            out.write_string(source)
            i = next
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
fn byte_string(name : String) -> String {
  for unit in name.code_units() {
    if unit >= 128 {
      return @bytere.argument(name)
    }
  }
  name
}

///|
/// One exclusion set can mix Unicode patterns with malformed byte patterns.
/// Prepare each representation only if a rule actually needs it.
priv struct Candidate {
  path : String
  mut bytes : String?
  mut scalars : @bytere.Utf8Record?
}

///|
fn Candidate::new(path : String) -> Candidate {
  { path, bytes: None, scalars: None, }
}

///|
fn Candidate::matches(self : Candidate, glob : Glob) -> Bool {
  match glob {
    Bytes(pattern) => {
      let name = self.bytes.unwrap_or_else(() => {
        let name = byte_string(self.path)
        self.bytes = Some(name)
        name
      })
      pattern.find_span(name, whole=true) is Some(_)
    }
    Scalars(pattern) => {
      let record = self.scalars.unwrap_or_else(() => {
        let record = @bytere.Utf8Record::new(@utf8.encode(self.path))
        self.scalars = Some(record)
        record
      })
      pattern.find_span(record, whole=true) is Some(_)
    }
    Components([only]) => !self.path.contains("/") && self.matches(only)
    Components(patterns) => {
      let parts = self.path.split("/")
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

///|
pub fn Glob::matches(self : Glob, path : String) -> Bool {
  Candidate::new(path).matches(self)
}
