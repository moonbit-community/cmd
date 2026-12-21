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
    err => {
      let message = err.gnu_message()
      raise ParseError(
        "failed to compile regular expression '\{source}': \{message}",
      )
    }
  }
}
