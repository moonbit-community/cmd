///|
priv struct Wanted {
  name : Bytes
  options : MatchOptions
  pattern : PathPattern?
  exclusions : Int32
  mut found : UInt64
}

///|
pub(all) struct Operand {
  name : Bytes
  directory : String
  options : MatchOptions
  exclusions : Int32
}

///|
priv enum Search {
  All(pending~ : Int32)
  Listed
  Starting
  Ordered(Int32)
}

///|
pub struct Selection {
  priv wanted : Array[Wanted]
  priv occurrence : UInt64
  priv options : MatchOptions
  priv rules : Array[PathPattern]
  priv mut active_rules : Int32
  priv mut warn_implicit : Bool
  priv mut search : Search
  priv mut complete : Bool
}

///|
pub(all) enum MissingMember {
  NotFound(Bytes, warn~ : Bool)
  MissingOccurrence(Bytes, warn~ : Bool)
}

///|
pub fn Operand::new(
  raw : String,
  options : MatchOptions,
  exclusions : Int32,
  unquote~ : Bool,
  directory~ : String = "",
) -> Operand {
  let trimmed = raw.trim_end(chars="/")
  let bytes = @utf8.encode(
    if trimmed.is_empty() && !raw.is_empty() {
      "/"
    } else {
      trimmed
    },
  )
  let name = if unquote && bytes.find(b"\\") is Some(_) {
    unquote_name(bytes)
  } else {
    bytes
  }
  { name, directory, options, exclusions, }
}

///|
fn unquote_name(bytes : Bytes) -> Bytes {
  let out = Buffer()
  for i = 0; i < bytes.length(); {
    let byte = bytes[i]
    guard byte == b'\\' && bytes.get(i + 1) is Some(next) else {
      out.write_byte(byte)
      continue i + 1
    }
    if next is (b'0'..<=b'7') {
      let mut end = i + 1
      let mut value = 0
      while end < (i + 4).min(bytes.length()) && bytes[end] is (b'0'..<=b'7') {
        value = value * 8 + bytes[end].to_int() - 48
        end += 1
      }
      if value.to_byte() == 0 {
        break
      }
      out.write_byte(value.to_byte())
      continue end
    }
    let decoded = match next {
      b'a' => 7
      b'b' => 8
      b't' => 9
      b'n' => 10
      b'v' => 11
      b'f' => 12
      b'r' => 13
      b'?' => 127
      b'\\' => 92
      _ => {
        out.write_byte(byte)
        next.to_int()
      }
    }
    out.write_byte(decoded.to_byte())
    continue i + 2
  }
  out.to_bytes()
}

///|
pub fn Selection::new(
  names : ArrayView[Operand],
  occurrence~ : UInt64,
  options~ : MatchOptions,
  same_order~ : Bool,
  rules~ : Array[PathPattern],
  start? : String,
) -> Selection {
  let wanted : Array[Wanted] = []
  if start is Some(name) && (!same_order || names.is_empty()) {
    // The starting member is registered before positional options are read.
    wanted.push({
      name: @utf8.encode(name),
      options: default_options,
      pattern: None,
      exclusions: rules.length(),
      found: 0UL,
    })
  }
  for operand in names {
    let name = operand.name
    wanted.push({
      name,
      options: operand.options,
      pattern: PathPattern::for_operand(name, operand.options),
      exclusions: operand.exclusions,
      found: 0UL,
    })
  }
  let search = if wanted.is_empty() {
    All(pending=0)
  } else if same_order {
    Ordered(0)
  } else if start is Some(_) {
    Starting
  } else {
    Listed
  }
  let (active_rules, wildcards) = if search is Ordered(index) &&
    !names.is_empty() {
    (wanted[index].exclusions, wanted[index].options.wildcards)
  } else {
    (rules.length(), options.wildcards)
  }
  {
    wanted,
    occurrence,
    options,
    rules,
    active_rules,
    warn_implicit: wildcards == Default,
    search,
    complete: false,
  }
}

///|
fn Wanted::matches(self : Wanted, name : Bytes, path : StringView) -> Bool {
  guard !self.name.is_empty() else { return false }
  if self.pattern is Some(pattern) {
    return pattern.matches(path)
  }
  name == self.name ||
  (
    self.options.recursive &&
    name.get(self.name.length()) == Some(b'/') &&
    name.has_prefix(self.name)
  )
}

///|
fn Selection::accept(self : Selection, name : Bytes, path : StringView) -> Bool {
  let chosen = match self.search {
    All(..) => return true
    Ordered(index) => {
      let old = self.wanted[index]
      let (next, current) = if old.found > 0UL && !old.matches(name, path) {
        guard self.wanted.get(index + 1) is Some(next) else {
          self.active_rules = self.rules.length()
          self.warn_implicit = self.options.wildcards == Default
          return false
        }
        self.search = Ordered(index + 1)
        self.active_rules = next.exclusions
        self.warn_implicit = next.options.wildcards == Default
        (index + 1, next)
      } else {
        (index, old)
      }
      if current.name.is_empty() {
        self.search = All(pending=next + 1)
        return true
      }
      guard current.matches(name, path) else { return false }
      current
    }
    Starting | Listed => {
      if self.wanted[0].name.is_empty() {
        self.search = All(pending=self.wanted.length())
        return true
      }
      if self.search is Starting {
        let marker = self.wanted[0]
        guard marker.matches(name, path) else { return false }
        self.search = Listed
        marker
      } else {
        guard self.wanted
          .iter()
          .find_first(wanted => wanted.matches(name, path))
          is Some(found) else {
          return false
        }
        found
      }
    }
  }
  let recursive = if self.search is Ordered(_) {
    chosen.options.recursive
  } else {
    self.options.recursive
  }
  if chosen.found == 0UL ||
    !recursive ||
    name.get(chosen.name.length()) != Some(b'/') {
    chosen.found += 1UL
  }
  self.occurrence == 0UL || chosen.found == self.occurrence
}

///|
fn Selection::select(self : Selection, entry : Entry) -> Bool {
  if self.complete {
    return false
  }
  if self.search is All(..) && self.occurrence == 0UL {
    return !excluded(self.rules[:self.active_rules], entry.name)
  }
  let had_slash = entry.name.has_suffix("/")
  let path = if had_slash {
    entry.name.trim_end(chars="/")
  } else {
    entry.name[:]
  }
  let name = @utf8.encode(path)
  let matched = self.accept(name, path)
  if self.occurrence > 0UL && !had_slash {
    // GNU tar finishes after the requested occurrences, allowing descendants
    // of a selected directory to follow its header.
    let done = fn(item : Wanted) {
      (item.name.is_empty() || item.found >= self.occurrence) &&
      name.get(item.name.length()) != Some(b'/')
    }
    self.complete = match self.search {
      All(..) => true
      Ordered(index) => done(self.wanted[index])
      Listed | Starting => self.wanted.all(done)
    }
  }
  matched && !excluded(self.rules[:self.active_rules], entry.name)
}

///|
pub fn Selection::missing(self : Selection) -> Array[MissingMember] {
  let pending = match self.search {
    Ordered(index) => index
    All(pending~) => pending
    Listed | Starting => 0
  }
  let result = []
  for offset, item in self.wanted[pending:] {
    if item.name.is_empty() {
      continue
    }
    let warn = if self.search is Ordered(_) && offset > 0 {
      item.options.wildcards == Default
    } else {
      self.warn_implicit
    }
    if item.found == 0UL {
      result.push(NotFound(item.name, warn~))
    } else if item.found < self.occurrence {
      result.push(MissingOccurrence(item.name, warn~))
    }
  }
  result
}
