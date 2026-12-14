///|
priv enum Syntax {
  Shell
  Cvs
  Bazaar
  Mercurial
}

///|
priv struct Group {
  negated : Bool
  globs : @fswalk.Exclusions
  regex : Array[@bytere.Pattern]
}

///|
pub struct IgnorePatterns {
  priv syntax : Syntax
  priv mut regex : Bool
  priv groups : Array[Group]
}

///|
pub fn IgnorePatterns::new(file : String) -> IgnorePatterns {
  let syntax = match file {
    ".cvsignore" => Cvs
    ".bzrignore" => Bazaar
    ".hgignore" => Mercurial
    _ => Shell
  }
  { syntax, regex: syntax is Mercurial, groups: [], }
}

///|
fn IgnorePatterns::pattern(
  self : IgnorePatterns,
  pattern : StringView,
  regex~ : Bool = false,
  negated~ : Bool = false,
) -> Unit {
  if pattern.is_empty() {
    return
  }
  let group = match self.groups.last() {
    Some(previous) if previous.negated == negated => previous
    _ => {
      let group : Group = {
        negated,
        globs: @fswalk.Exclusions::new(),
        regex: [],
      }
      self.groups.push(group)
      group
    }
  }
  // GNU tar indexes plain patterns as literal names even in regexp mode.
  // Anchors and alternation alone do not switch on regexp matching.
  if regex && pattern.iter().any(c => c is ('*' | '?' | '[' | '.' | '(' | '{')) {
    let re = @bytere.compile_posix(
      pattern.to_owned(),
      extended=true,
      gnu_extensions=true,
    ) catch {
      _ => return
    }
    group.regex.push(re)
  } else {
    group.globs.add(@bytere.bytes(pattern), wildcards=!regex, match_slash=false)
  }
}

///|
pub fn IgnorePatterns::add(self : IgnorePatterns, line : Bytes) -> Unit {
  let text = @bytere.text(line[:line.find(b"\x00").unwrap_or(line.length())])
  let item = text.trim(chars=" \t\r\n\u000b\u000c")
  if item.is_empty() {
    return
  }
  if self.syntax is Cvs {
    let mut start = 0
    for i, c in item {
      if c is (' ' | '\t' | '\r' | '\n' | '\u000b' | '\u000c') {
        self.pattern(item[start:i])
        start = i + 1
      }
    }
    self.pattern(item[start:])
    return
  }
  if item.has_prefix("#") {
    return
  }
  match self.syntax {
    Mercurial =>
      match item {
        "syntax: glob" => self.regex = false
        "syntax: regexp" => self.regex = true
        _ => self.pattern(item, regex=self.regex)
      }
    Bazaar => {
      let force = item.has_prefix("!!")
      let negated = !force && item.has_prefix("!")
      let body = if force {
        item[2:]
      } else if negated {
        item[1:]
      } else {
        item
      }
      if body.strip_prefix("RE:") is Some(expr) {
        self.pattern(expr, regex=true, negated~)
      } else {
        self.pattern(body, negated~)
      }
    }
    _ => self.pattern(item)
  }
}

///|
pub fn IgnorePatterns::matches(
  self : IgnorePatterns,
  path : String,
  leaf : String,
) -> Bool {
  for i = self.groups.length() - 1; i >= 0; i = i - 1 {
    let group = self.groups[i]
    if group.globs.matches(leaf) || group.globs.matches(path) {
      return !group.negated
    }
    if !group.regex.is_empty() {
      let base = @bytere.argument(leaf)
      let full = @bytere.argument(path)
      if group.regex.any(re => re.is_match(base) || re.is_match(full)) {
        return !group.negated
      }
    }
  }
  self.groups.get(0) is Some({ negated: true, .. })
}
