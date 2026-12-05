///|
#derive(Eq)
pub(all) enum Wildcards {
  Default
  Enabled
  Disabled
}

///|
pub(all) struct MatchOptions {
  recursive : Bool
  anchored : Bool?
  insensitive : Bool
  wildcards : Wildcards
  match_slash : Bool
}

///|
pub let default_options : MatchOptions = {
  recursive: true,
  anchored: None,
  insensitive: false,
  wildcards: Default,
  match_slash: true,
}

///|
priv enum Matcher {
  Names(@fswalk.Exclusions)
  Glob(@fswalk.Glob)
}

///|
pub struct PathPattern {
  priv matcher : Matcher
  priv recursive : Bool
  priv anchored : Bool
}

///|
pub fn PathPattern::exclude(
  patterns : ArrayView[String],
  options : MatchOptions,
) -> PathPattern {
  let names = @fswalk.Exclusions::new()
  for pattern in patterns {
    names.add(
      @utf8.encode(pattern),
      insensitive=options.insensitive,
      wildcards=options.wildcards != Disabled,
      match_slash=options.match_slash,
    )
  }
  PathPattern::from_exclusions(names, options)
}

///|
pub fn PathPattern::from_exclusions(
  names : @fswalk.Exclusions,
  options : MatchOptions,
) -> PathPattern {
  {
    matcher: Names(names),
    recursive: options.recursive,
    anchored: options.anchored.unwrap_or(false),
  }
}

///|
pub fn PathPattern::backups() -> PathPattern {
  PathPattern::exclude([".#*", "*~", "#*#"], {
    ..default_options,
    recursive: false,
  })
}

///|
pub fn PathPattern::vcs() -> PathPattern {
  PathPattern::exclude(
    [
      "CVS", ".cvsignore", "RCS", "SCCS", ".svn", ".git", ".gitignore", ".gitattributes",
      ".gitmodules", ".arch-ids", "{arch}", "=RELEASE-ID", "=meta-update", "=update",
      ".bzr", ".bzrignore", ".bzrtags", ".hg", ".hgignore", ".hgtags", "_darcs",
    ],
    default_options,
  )
}

///|
fn PathPattern::for_operand(
  name : Bytes,
  options : MatchOptions,
) -> PathPattern? {
  let anchored = options.anchored.unwrap_or(true)
  if anchored && !options.insensitive && options.wildcards != Enabled {
    return None
  }
  let matcher = if options.wildcards == Enabled {
    Glob(
      @fswalk.Glob::from_bytes(
        name,
        insensitive=options.insensitive,
        match_slash=options.match_slash,
      ),
    )
  } else {
    let names = @fswalk.Exclusions::new()
    names.add(name, insensitive=options.insensitive, wildcards=false)
    Names(names)
  }
  Some({ matcher, recursive: options.recursive, anchored, })
}

///|
fn Matcher::matches(self : Matcher, path : StringView) -> Bool {
  match self {
    Names(names) => names.matches(path.to_owned())
    Glob(pattern) => pattern.matches(path.to_owned())
  }
}

///|
fn PathPattern::matches(self : PathPattern, name : StringView) -> Bool {
  for start = 0; start <= name.length(); {
    let suffix = name[start:]
    if self.matcher.matches(suffix) {
      return true
    }
    if self.recursive {
      for i, ch in suffix {
        if ch == '/' && self.matcher.matches(suffix[:i]) {
          return true
        }
      }
    }
    guard !self.anchored && suffix.find("/") is Some(slash) else { break }
    let mut next = start + slash + 1
    while next < name.length() && name[next] == '/' {
      next += 1
    }
    continue next
  }
  false
}

///|
pub fn excluded(rules : ArrayView[PathPattern], path : String) -> Bool {
  guard !rules.is_empty() else { return false }
  let name = path.trim_end(chars="/")
  rules.any(rule => rule.matches(name))
}
