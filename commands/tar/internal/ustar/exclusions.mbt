///|
pub struct Exclusion {
  priv patterns : @fswalk.Exclusions
  priv recursive : Bool
}

///|
pub fn Exclusion::new(
  patterns : ArrayView[String],
  recursive~ : Bool,
) -> Exclusion {
  let names = @fswalk.Exclusions::new()
  for pattern in patterns {
    names.add(@utf8.encode(pattern))
  }
  { patterns: names, recursive, }
}

///|
pub fn Exclusion::backups() -> Exclusion {
  Exclusion::new([".#*", "*~", "#*#"], recursive=false)
}

///|
pub fn Exclusion::vcs() -> Exclusion {
  Exclusion::new(
    [
      "CVS", ".cvsignore", "RCS", "SCCS", ".svn", ".git", ".gitignore", ".gitattributes",
      ".gitmodules", ".arch-ids", "{arch}", "=RELEASE-ID", "=meta-update", "=update",
      ".bzr", ".bzrignore", ".bzrtags", ".hg", ".hgignore", ".hgtags", "_darcs",
    ],
    recursive=true,
  )
}

///|
pub fn excluded(rules : ArrayView[Exclusion], path : String) -> Bool {
  guard !rules.is_empty() else { return false }
  let name = path.trim_end(chars="/")
  for start = 0; start <= name.length(); {
    let suffix = name[start:]
    let whole = suffix.to_owned()
    if rules.any(rule => rule.patterns.matches(whole)) {
      return true
    }
    for i, ch in suffix {
      if ch == '/' {
        let prefix = suffix[:i].to_owned()
        if rules.any(rule => rule.recursive && rule.patterns.matches(prefix)) {
          return true
        }
      }
    }
    guard suffix.find("/") is Some(slash) else { break }
    continue start + slash + 1
  }
  false
}
