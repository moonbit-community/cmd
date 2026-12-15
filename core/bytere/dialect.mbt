///|
/// GNU regex syntaxes used by findutils. Ed and sed use PosixBasic.
/// The names posix-egrep and egrep both select Egrep.
pub(all) enum RegexDialect {
  Emacs
  FindutilsDefault
  PosixBasic
  PosixMinimalBasic
  PosixExtended
  Grep
  Egrep
  Awk
  GnuAwk
  PosixAwk
}

///|
priv enum Spelling {
  Plain
  Escaped
  Disabled
}

///|
priv enum LeadingRepeat {
  Literal
  Ignore
  Reject
}

///|
priv enum Dot {
  AnyChar
  ExceptNewline
  ExceptNul
}

///|
priv struct Grammar {
  groups : Spelling
  alternation : Spelling
  plus_question : Spelling
  intervals : Spelling
  leading_star : LeadingRepeat
  leading_plus : LeadingRepeat
  leading_interval : LeadingRepeat
  strict_basic_dup : Bool
  literal_bad_interval : Bool
  ordinary_close : Bool
  independent_anchors : Bool
  line_anchors : Bool
  newline_alt : Bool
  dot : Dot
  named_classes : Bool
  collating_elements : Bool
  bracket_escapes : Bool
  empty_ranges : Bool
  gnu_escapes : Bool
  backrefs : Bool
  gnu_compile : Bool
}

///|
fn RegexDialect::grammar(self : RegexDialect) -> Grammar {
  let emacs = self is (Emacs | FindutilsDefault)
  let basic = self is (PosixBasic | PosixMinimalBasic | Grep)
  let extended = !emacs && !basic
  let minimal = self is PosixMinimalBasic
  let leading : LeadingRepeat = match self {
    PosixExtended | PosixAwk => Reject
    Egrep => Ignore
    _ => Literal
  }
  {
    groups: if extended {
      Plain
    } else {
      Escaped
    },
    alternation: if minimal {
      Disabled
    } else if extended {
      Plain
    } else {
      Escaped
    },
    plus_question: if minimal {
      Disabled
    } else if basic {
      Escaped
    } else {
      Plain
    },
    intervals: if emacs || self is Awk {
      Disabled
    } else if extended {
      Plain
    } else {
      Escaped
    },
    leading_star: leading,
    leading_plus: leading,
    leading_interval: if self is PosixBasic {
      Reject
    } else {
      leading
    },
    strict_basic_dup: self is PosixBasic,
    literal_bad_interval: self is (GnuAwk | PosixAwk | Egrep),
    ordinary_close: extended,
    independent_anchors: extended,
    line_anchors: true,
    newline_alt: self is (Grep | Egrep),
    dot: match self {
      Emacs => ExceptNewline
      FindutilsDefault | GnuAwk | Grep | Egrep => AnyChar
      _ => ExceptNul
    },
    named_classes: !emacs,
    collating_elements: true,
    bracket_escapes: self is (Awk | PosixAwk | GnuAwk),
    empty_ranges: emacs,
    gnu_escapes: !(self is (Awk | PosixAwk)),
    backrefs: !(self is Awk),
    gnu_compile: true,
  }
}

///|
/// Compile a POSIX basic or extended regex for byte records, including
/// embedded newlines and NULs. GNU extensions enable word assertions and
/// the additional escaped BRE operators used under POSIXLY_CORRECT.
///
/// ```mbt check
/// test {
///   let literal = @bytere.compile_posix("a\\+")
///   assert_true(literal.is_match("a+"))
///   assert_false(literal.is_match("aaa"))
/// }
/// ```
pub fn compile_posix(
  source : String,
  extended~ : Bool = false,
  gnu_extensions~ : Bool = false,
  ignore_case~ : Bool = false,
) -> Pattern raise PatternError {
  let dialect : RegexDialect = if extended { PosixExtended } else { PosixBasic }
  let grammar = dialect.grammar()
  let operators = if extended || gnu_extensions {
    grammar.alternation
  } else {
    Disabled
  }
  compile_bytes(
    source,
    {
      ..grammar,
      ordinary_close: true,
      line_anchors: false,
      dot: AnyChar,
      alternation: operators,
      plus_question: operators,
      gnu_escapes: gnu_extensions,
    },
    ignore_case,
  )
}

///|
/// A compiled whole-string predicate. C matches bytes. UTF-8 matches scalars.
enum WholeRegex {
  BytePattern(Pattern)
  ScalarPattern(Utf8Pattern)
}

///|
/// Compile a GNU syntax once for tests against complete strings.
///
/// ```mbt check
/// test {
///   let expression = @bytere.WholeRegex::compile("a(b|c)+", PosixExtended, CBytes)
///   assert_true(expression.matches("abc"))
///   assert_false(expression.matches("xabc"))
/// }
/// ```
pub fn WholeRegex::compile(
  source : String,
  dialect : RegexDialect,
  profile : @textwidth.Profile,
  ignore_case~ : Bool = false,
) -> WholeRegex raise PatternError {
  let grammar = dialect.grammar()
  match profile {
    CBytes => BytePattern(compile_bytes(argument(source), grammar, ignore_case))
    Utf8 =>
      ScalarPattern(compile_scalars([source], grammar, false, ignore_case))
  }
}

///|
pub fn WholeRegex::matches(self : WholeRegex, value : String) -> Bool {
  match self {
    BytePattern(pattern) =>
      pattern.search(
        argument(value),
        0,
        true,
        false,
        false,
        restore_registers=false,
      )
      is Some(_)
    ScalarPattern(pattern) => {
      let record = Utf8Record::new(@utf8.encode(value))
      if pattern.entry >= 0 {
        pattern.regular(record, 0, true, false) is Some(_)
      } else {
        let input = CaptureInput::ScalarText(record, pattern.sets)
        pattern.captures.any(re => {
          re.reference_result(input, 0, true, false, false) is Matched(_)
        })
      }
    }
  }
}

///|
/// Existing record matchers operate on already separated grep/sed records.
/// Preserve their newline, grouping and diagnostic conventions.
fn Grammar::record(
  extended : Bool,
  emacs : Bool,
  grep_syntax : Bool,
) -> Grammar {
  let group : Spelling = if extended { Plain } else { Escaped }
  {
    groups: group,
    alternation: group,
    plus_question: if extended || emacs {
      Plain
    } else {
      Escaped
    },
    intervals: if emacs {
      Disabled
    } else {
      group
    },
    leading_star: if extended {
      Reject
    } else {
      Literal
    },
    leading_plus: if extended || !emacs {
      Reject
    } else {
      Literal
    },
    leading_interval: if extended && grep_syntax {
      Literal
    } else {
      Reject
    },
    strict_basic_dup: false,
    literal_bad_interval: extended && grep_syntax,
    ordinary_close: extended && grep_syntax,
    independent_anchors: extended,
    line_anchors: emacs,
    newline_alt: false,
    dot: if emacs {
      ExceptNewline
    } else {
      AnyChar
    },
    named_classes: !emacs,
    collating_elements: !emacs,
    bracket_escapes: false,
    empty_ranges: emacs,
    gnu_escapes: true,
    backrefs: true,
    gnu_compile: false,
  }
}
