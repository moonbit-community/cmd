///|
priv struct LinePatterns {
  sources : Array[String]
  mut latest : @compare.LinePattern?
  profile : @textwidth.Profile
}

///|
fn LinePatterns::new(profile : @textwidth.Profile) -> LinePatterns {
  { sources: [], latest: None, profile, }
}

///|
fn LinePatterns::add(self : LinePatterns, source : String) -> Unit raise {
  self.latest = Some(line_pattern(source, self.profile))
  self.sources.push(source)
}

///|
fn LinePatterns::combined(self : LinePatterns) -> @compare.LinePattern? raise {
  if self.sources.length() < 2 {
    self.latest
  } else {
    Some(line_pattern(self.sources.join("\\|"), self.profile))
  }
}

///|
fn line_pattern(
  source : String,
  profile : @textwidth.Profile,
) -> @compare.LinePattern raise {
  @compare.LinePattern::compile(source, profile) catch {
    @bytere.PatternError(reason) => {
      let message = match reason {
        "unterminated bracket expression" | "unterminated bracket element" =>
          if source.has_suffix("[") || source.has_suffix("[^") {
            "Invalid regular expression"
          } else {
            "Unmatched [, [^, [:, [., or [="
          }
        "invalid bracket range" => "Invalid range end"
        "invalid character class name" => "Invalid character class name"
        "invalid C-locale collating element" => "Invalid collation character"
        "unmatched opening parenthesis" => "Unmatched ( or \\("
        "unmatched closing parenthesis" => "Unmatched ) or \\)"
        "trailing backslash in regular expression" => "Trailing backslash"
        "invalid backreference" => "Invalid back reference"
        "invalid repetition interval" if source.rev_find("\\{") is Some(start) &&
          !source[start:].contains("\\}") => "Unmatched \\{"
        "invalid repetition interval"
        | "empty repetition interval"
        | "reversed repetition interval" => "Invalid content of \\{\\}"
        "repetition interval exceeds 32767" => "Regular expression too big"
        _ => reason
      }
      raise DiffError(@quoting.shell_name(source, profile~) + ": " + message)
    }
    error => raise error
  }
}
