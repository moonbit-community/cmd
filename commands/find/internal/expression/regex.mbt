///|
let regex_types : Array[(String, @bytere.RegexDialect)] = [
  ("findutils-default", FindutilsDefault),
  ("ed", PosixBasic),
  ("emacs", Emacs),
  ("gnu-awk", GnuAwk),
  ("grep", Grep),
  ("posix-awk", PosixAwk),
  ("awk", Awk),
  ("posix-basic", PosixBasic),
  ("posix-egrep", Egrep),
  ("egrep", Egrep),
  ("posix-extended", PosixExtended),
  ("posix-minimal-basic", PosixMinimalBasic),
  ("sed", PosixBasic),
]

///|
fn parse_regex_type(name : String) -> @bytere.RegexDialect raise ParseError {
  for (spelling, dialect) in regex_types {
    if name == spelling {
      return dialect
    }
  }
  let valid = regex_types.map(pair => @quoting.locale_word(pair.0)).join(", ")
  raise ParseError(
    "Unknown regular expression type \{@quoting.locale_word(name)}; valid types are \{valid}.",
  )
}

///|
fn parse_regex(
  source : String,
  dialect : @bytere.RegexDialect,
  insensitive~ : Bool,
) -> @bytere.WholeRegex raise ParseError {
  @bytere.WholeRegex::compile(
    source,
    dialect,
    @textwidth.current(),
    ignore_case=insensitive,
  ) catch {
    @bytere.PatternError(reason) => {
      let message = match reason {
        "unmatched opening parenthesis" => "Unmatched ( or \\("
        "unmatched closing parenthesis" => "Unmatched ) or \\)"
        "trailing backslash in regular expression" => "Trailing backslash"
        "invalid backreference" => "Invalid back reference"
        "invalid bracket range" => "Invalid range end"
        "invalid character class name" => "Invalid character class name"
        "invalid C-locale collating element" | "Invalid collation character" =>
          "Invalid collation character"
        "unterminated bracket expression" | "unterminated bracket element" =>
          "Unmatched [, [^, [:, [., or [="
        "repetition operator has no preceding expression" =>
          "Invalid preceding regular expression"
        "invalid repetition interval"
        | "reversed repetition interval"
        | "empty repetition interval" => "Invalid content of \\{\\}"
        "unmatched interval opening" => "Unmatched \\{"
        "repetition interval exceeds 32767" => "Regular expression too big"
        _ => "Invalid regular expression"
      }
      raise ParseError(
        "failed to compile regular expression '\{source}': \{message}",
      )
    }
  }
}
