///|
pub enum LinePattern {
  BytePattern(@bytere.RecordMatcher)
  UnicodePattern(@bytere.Utf8Pattern)
}

///|
fn bracket_end(chars : Array[Char], start : Int32) -> Int32 {
  let mut i = start + 1
  if chars.get(i) == Some('^') {
    i += 1
  }
  if chars.get(i) == Some(']') {
    i += 1
  }
  while i < chars.length() {
    if chars[i] == ']' {
      return i + 1
    }
    if chars[i] == '[' &&
      chars.get(i + 1) is Some(marker) &&
      marker is (':' | '.' | '=') {
      i += 2
      while i + 1 < chars.length() &&
            !(chars[i] == marker && chars[i + 1] == ']') {
        i += 1
      }
      i = (i + 2).min(chars.length())
    } else {
      i += 1
    }
  }
  i
}

///|
// GNU grep syntax treats a newline outside brackets as an alternative. A
// backreference cannot refer to a capture in a preceding sibling alternative.
fn diff_bre(source : String) -> String raise @bytere.PatternError {
  if !source.contains("\\") && !source.contains("\n") && !source.contains("^*") {
    return source
  }
  let chars = source.iter().collect()
  let out = StringBuilder()
  let mut groups = 0
  let scopes : Array[(Int32, Int32)] = [(0, 0)]
  let mut available = 0
  let mut first = true
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    i += 1
    if c == '[' {
      let end = bracket_end(chars, i - 1)
      for j in (i - 1)..<end {
        out.write_char(chars[j])
      }
      i = end
    } else if c == '\n' {
      out.write_string("\\|")
      available = scopes.last().unwrap().1
      first = true
      continue
    } else if c == '\\' && i < chars.length() {
      let escaped = chars[i]
      i += 1
      if first && escaped is ('+' | '?' | '{') {
        out.write_char(escaped)
      } else {
        out.write_char(c)
        out.write_char(escaped)
        match escaped {
          '(' => {
            groups += 1
            scopes.push((groups, available))
            first = true
            continue
          }
          ')' if scopes.length() > 1 => {
            let (group, outer) = scopes.pop().unwrap()
            available = outer
            for n in group..<=groups.min(9) {
              available = available | (1 << n)
            }
          }
          '|' => {
            available = scopes.last().unwrap().1
            first = true
            continue
          }
          '1'..<='9' if (available & (1 << (escaped.to_int() - 48))) == 0 =>
            raise @bytere.PatternError("Invalid back reference")
          _ => ()
        }
      }
    } else if first && c == '^' {
      out.write_char(c)
      if chars.get(i) == Some('*') {
        out.write_string("\\*")
        i += 1
      } else if chars.get(i) == Some('\\') &&
        chars.get(i + 1) is Some(op) &&
        op is ('+' | '?' | '{') {
        out.write_char(op)
        i += 2
      }
    } else {
      out.write_char(c)
    }
    first = false
  }
  out.to_string()
}

///|
pub fn LinePattern::compile(
  source : String,
  profile : @textwidth.Profile,
) -> LinePattern raise {
  let pattern = diff_bre(source)
  match profile {
    CBytes =>
      BytePattern(
        @bytere.compile(@bytere.argument(pattern), grep_syntax=true).record_matcher(),
      )
    Utf8 =>
      UnicodePattern(
        @bytere.compile_utf8(
          [pattern],
          fixed=false,
          extended=false,
          ignore_case=false,
        ),
      )
  }
}

///|
fn LinePattern::matches(self : LinePattern, line : BytesView) -> Bool {
  match self {
    BytePattern(pattern) => pattern.matches(line)
    UnicodePattern(pattern) =>
      pattern.find_span(@bytere.Utf8Record::new(line)) is Some(_)
  }
}
