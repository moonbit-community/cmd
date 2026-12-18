///|
pub struct Exclusions {
  priv literals : Set[String]
  priv folded_literals : Set[String]
  priv profile : @textwidth.Profile
  priv patterns : Array[Glob]
}

///|
pub fn Exclusions::new() -> Exclusions {
  {
    literals: Set([]),
    folded_literals: Set([]),
    profile: @textwidth.current(),
    patterns: [],
  }
}

///|
pub fn Exclusions::is_empty(self : Exclusions) -> Bool {
  self.literals.is_empty() &&
  self.folded_literals.is_empty() &&
  self.patterns.is_empty()
}

///|
/// Fold filesystem names one scalar at a time for comparison in the active locale profile.
pub fn fold_name(name : String, profile : @textwidth.Profile) -> String {
  if profile is CBytes {
    return name.to_lower()
  }
  let result = StringBuilder(capacity=name.length())
  for ch in name {
    result.write_char(@unicode.to_simple_lowercase(ch))
  }
  result.to_string()
}

///|
pub fn Exclusions::matches(self : Exclusions, path : String) -> Bool {
  if self.literals.contains(path) ||
    (
      !self.folded_literals.is_empty() &&
      self.folded_literals.contains(fold_name(path, self.profile))
    ) {
    return true
  }
  guard !self.patterns.is_empty() else { return false }
  let candidate = Candidate::new(path)
  self.patterns.any(p => candidate.matches(p))
}

///|
pub fn Exclusions::add(
  self : Exclusions,
  pattern : BytesView,
  insensitive~ : Bool = false,
  wildcards~ : Bool = true,
  match_slash~ : Bool = true,
) -> Unit {
  if !wildcards {
    self.add_literal(pattern, insensitive~)
    return
  }
  let mut i = 0
  let mut escaped = false
  while i < pattern.length() {
    match pattern[i] {
      b'*' | b'?' | b'[' => {
        self.patterns.push(
          compile_bytes(pattern, self.profile, insensitive~, match_slash~),
        )
        return
      }
      b'\\' if i + 1 < pattern.length() => {
        escaped = true
        i += 2
      }
      _ => i += 1
    }
  }
  if escaped {
    let out = @buffer.Buffer(capacity=pattern.length())
    let mut i = 0
    while i < pattern.length() {
      if pattern[i] == b'\\' && i + 1 < pattern.length() {
        i += 1
      }
      out.write_byte(pattern[i])
      i += 1
    }
    self.add_literal(out.to_bytes(), insensitive~)
  } else {
    self.add_literal(pattern, insensitive~)
  }
}

///|
fn Exclusions::add_literal(
  self : Exclusions,
  literal : BytesView,
  insensitive~ : Bool,
) -> Unit {
  // Public filesystem names are strings. A malformed literal cannot name an entry.
  try @utf8.decode(literal, ignore_bom=false) catch {
    _ => ()
  } noraise {
    name =>
      if insensitive {
        self.folded_literals.insert(fold_name(name, self.profile))
      } else {
        self.literals.insert(name)
      }
  }
}

///|
pub suberror ExcludeFileError {
  ExcludeFileError(String)
}

///|
pub async fn Exclusions::read_patterns(
  self : Exclusions,
  reader : &@io.BinaryReader,
  insensitive~ : Bool = false,
  wildcards~ : Bool = true,
  match_slash~ : Bool = true,
) -> Unit {
  let lines = @stream.LineScanner::from_binary(reader)
  while lines.next() is Some(line) {
    let data = line.data
    let mut end = data.length()
    while end > 0 && data[end - 1] is (b' ' | b'\t' | b'\r' | 11 | 12) {
      end -= 1
    }
    if end > 0 {
      let value = data[:end]
      self.add(
        value[:value.find(b"\x00").unwrap_or(end)],
        insensitive~,
        wildcards~,
        match_slash~,
      )
    }
  }
}

///|
pub async fn Exclusions::read_file(
  self : Exclusions,
  path : String,
  insensitive~ : Bool = false,
  wildcards~ : Bool = true,
  match_slash~ : Bool = true,
) -> Unit raise ExcludeFileError {
  if path.is_empty() {
    raise ExcludeFileError("No such file or directory")
  }
  try {
    if path == "-" {
      self.read_patterns(@stdio.stdin, insensitive~, wildcards~, match_slash~)
    } else {
      let file = @binary_fs.open(path, mode=ReadOnly)
      defer file.close()
      self.read_patterns(file, insensitive~, wildcards~, match_slash~)
    }
  } catch {
    err => {
      let cause = @stream.transport_cause(err)
      let reason = match cause {
        @os_error.OsError(NotFound, ..) => @pathresolve.missing_reason(path)
        @os_error.OsError(NotDirectory, ..) => "Not a directory"
        _ if path != "-" &&
          (try (@binary_fs.kind(path, follow_symlink=true) is Directory) catch {
            _ => false
          }) => "Is a directory"
        @os_error.OsError(AccessDenied, ..) => "Permission denied"
        _ => cause.to_string()
      }
      raise ExcludeFileError(reason)
    }
  }
}
