///|
#derive(Eq, Hash)
priv enum Assertion {
  Begin
  End
  LineBegin
  LineEnd
  WordBegin
  WordEnd
  WordBoundary
  NotWordBoundary
}

///|
priv enum Tree {
  Empty
  Literal(Int32)
  Any
  Class(Array[Bool])
  Assert(Assertion)
  Sequence(Array[Tree])
  Choice(Array[Tree])
  Repeat(Tree, Int32, Int32?)
  Capture(Int32, Tree)
  Reference(Int32)
}

///|
priv struct Parser {
  scalar_sets : Array[ScalarSet]?
  source : String
  grammar : Grammar
  ignore_case : Bool
  mut index : Int32
  mut groups : Int32
  mut available : Int32
  mut backreferences : Bool
  mut depth : Int32
}

///|
fn Parser::new(
  source : String,
  grammar : Grammar,
  ignore_case : Bool,
  scalar_sets? : Array[ScalarSet],
) -> Parser {
  {
    source,
    scalar_sets,
    grammar,
    ignore_case,
    index: 0,
    groups: 0,
    available: 0,
    backreferences: false,
    depth: 0,
  }
}

///|
fn Parser::parse(self : Parser) -> Tree raise PatternError {
  let tree = self.expression()
  guard self.index == self.source.length() else {
    raise PatternError("unmatched closing parenthesis")
  }
  tree
}

///|
fn Parser::code(self : Parser, index : Int32) -> Int32 {
  self.source[index].to_int()
}

///|
fn Parser::operator_width(self : Parser, code : Int32) -> Int32 {
  guard self.index < self.source.length() else { return 0 }
  let c = self.code(self.index)
  if code == 124 && c == 10 && self.grammar.newline_alt {
    return 1
  }
  let spelling = match code {
    40 | 41 => self.grammar.groups
    123 | 125 => self.grammar.intervals
    124 => self.grammar.alternation
    43 | 63 => self.grammar.plus_question
    _ => Plain
  }
  match spelling {
    Plain if c == code => 1
    Escaped if c == 92 &&
      self.index + 1 < self.source.length() &&
      self.code(self.index + 1) == code => 2
    _ => 0
  }
}

///|
fn Parser::operator(self : Parser, code : Int32) -> Bool {
  self.operator_width(code) != 0
}

///|
fn Parser::take(self : Parser, code : Int32) -> Bool {
  let width = self.operator_width(code)
  self.index += width
  width != 0
}

///|
fn Parser::expression(self : Parser) -> Tree raise PatternError {
  let before = self.available
  let branches = [self.sequence()]
  let mut completed = self.available
  while self.take(124) {
    if self.grammar.gnu_compile {
      self.available = before
    }
    branches.push(self.sequence())
    completed = completed | self.available
  }
  self.available = completed
  if branches.length() == 1 {
    branches[0]
  } else {
    Choice(branches)
  }
}

///|
fn Parser::sequence(self : Parser) -> Tree raise PatternError {
  let parts : Array[Tree] = []
  while self.index < self.source.length() &&
        !self.operator(124) &&
        !(self.operator(41) && (!self.grammar.ordinary_close || self.depth > 0)) {
    let mut item = if self.operator(42) ||
      self.operator(43) ||
      self.operator(63) ||
      self.operator(123) {
      let code = if self.code(self.index) == 92 {
        self.code(self.index + 1)
      } else {
        self.code(self.index)
      }
      let rule = match code {
        42 => self.grammar.leading_star
        123 => self.grammar.leading_interval
        _ => self.grammar.leading_plus
      }
      ignore(self.take(code))
      match rule {
        Reject =>
          raise PatternError("repetition operator has no preceding expression")
        Ignore => {
          // GNU egrep resumes inside the same atom after a leading repeat.
          // A closing parenthesis there is an ordinary character.
          guard self.take(41) else { continue }
          self.literal(41)
        }
        Literal => self.literal(code)
      }
    } else {
      self.atom(parts.is_empty())
    }
    if self.grammar.gnu_compile && item is Assert(_) {
      parts.push(item)
      continue
    }
    while true {
      if self.take(42) {
        item = Repeat(item, 0, None)
      } else if self.take(43) {
        item = Repeat(item, 1, None)
      } else if self.take(63) {
        item = Repeat(item, 0, Some(1))
      } else if self.operator(123) {
        ignore(self.take(123))
        let after_open = self.index
        if self.interval() is Some((minimum, maximum)) {
          item = Repeat(item, minimum, maximum)
        } else if self.grammar.literal_bad_interval {
          self.index = after_open
          parts.push(item)
          item = self.literal(123)
          continue
        } else if self.grammar.gnu_compile && self.index == self.source.length() {
          raise PatternError("unmatched interval opening")
        } else {
          raise PatternError("invalid repetition interval")
        }
      } else {
        break
      }
      if self.grammar.strict_basic_dup &&
        (self.operator(42) || self.operator(123)) {
        raise PatternError("repetition operator has no preceding expression")
      }
    }
    parts.push(item)
  }
  match parts.length() {
    0 => Empty
    1 => parts[0]
    _ => Sequence(parts)
  }
}

///|
fn Parser::number(self : Parser) -> Int32? raise PatternError {
  let begin = self.index
  let mut value = 0
  while self.index < self.source.length() &&
        self.code(self.index) >= 48 &&
        self.code(self.index) <= 57 {
    value = value * 10 + self.code(self.index) - 48
    // GNU regex.h defines RE_DUP_MAX as 32767. This is a syntax limit,
    // not a limit on the number of matching steps.
    if value > 32767 {
      raise PatternError("repetition interval exceeds 32767")
    }
    self.index += 1
  }
  if self.index == begin {
    None
  } else {
    Some(value)
  }
}

///|
priv enum IntervalBound {
  Valid(Int32?)
  Malformed
}

///|
/// GNU scans to the next comma or closing brace before deciding whether an
/// invalid interval is literal. End of input has a distinct diagnostic.
fn Parser::interval_bound(self : Parser) -> IntervalBound {
  let mut result : IntervalBound = Valid(None)
  while self.index < self.source.length() && !self.operator(125) {
    let before = self.index
    let mut c = self.next_code()
    let escaped = c == 92 && self.index < self.source.length()
    if escaped {
      c = self.next_code()
    }
    if c == 44 {
      self.index = before
      break
    }
    result = match result {
      Valid(value) if c >= 48 &&
        c <= 57 &&
        (!escaped || c == 48 || !self.grammar.backrefs) =>
        Valid(Some((value.unwrap_or(0) * 10 + c - 48).min(32768)))
      _ => Malformed
    }
  }
  if self.index == self.source.length() {
    Malformed
  } else {
    result
  }
}

///|
fn Parser::gnu_interval(self : Parser) -> (Int32, Int32?)? raise PatternError {
  guard self.interval_bound() is Valid(first) else { return None }
  let maximum = if self.take(125) {
    guard first is Some(_) else {
      raise PatternError("empty repetition interval")
    }
    first
  } else {
    // interval_bound stopped at a comma, possibly escaped.
    if self.code(self.index) == 92 {
      self.index += 1
    }
    self.index += 1
    guard self.interval_bound() is Valid(last) else { return None }
    guard self.take(125) else {
      raise PatternError("invalid repetition interval")
    }
    last
  }
  let minimum = first.unwrap_or(0)
  if maximum is Some(limit) && limit < minimum {
    raise PatternError("reversed repetition interval")
  }
  if maximum.unwrap_or(minimum) > 32767 {
    raise PatternError("repetition interval exceeds 32767")
  }
  Some((minimum, maximum))
}

///|
fn Parser::interval(self : Parser) -> (Int32, Int32?)? raise PatternError {
  if self.grammar.gnu_compile {
    return self.gnu_interval()
  }
  let first = self.number()
  let comma = self.index < self.source.length() && self.code(self.index) == 44
  if first is None && !comma {
    if self.operator(125) {
      raise PatternError("empty repetition interval")
    }
    return None
  }
  let minimum = first.unwrap_or(0)
  let maximum = if comma {
    self.index += 1
    self.number()
  } else {
    Some(minimum)
  }
  if !self.take(125) {
    return None
  }
  if maximum is Some(limit) && limit < minimum {
    raise PatternError("reversed repetition interval")
  }
  Some((minimum, maximum))
}

///|
fn Parser::atom(self : Parser, first : Bool) -> Tree raise PatternError {
  if self.take(40) {
    let group = self.groups
    self.groups += 1
    self.depth += 1
    let inner = self.expression()
    guard self.take(41) else {
      raise PatternError("unmatched opening parenthesis")
    }
    self.depth -= 1
    if group < 9 {
      self.available = self.available | (1 << group)
    }
    return Capture(group, inner)
  }
  let c = self.next_code()
  match c {
    46 =>
      match self.grammar.dot {
        AnyChar => Any
        ExceptNewline => self.make_class([Range('\n', '\n')], true)
        ExceptNul => self.make_class([Range('\u0000', '\u0000')], true)
      }
    91 => self.bracket()
    94 if self.grammar.independent_anchors || first =>
      Assert(if self.grammar.line_anchors { LineBegin } else { Begin })
    36 if self.grammar.independent_anchors ||
      self.index == self.source.length() ||
      self.operator(124) ||
      self.operator(41) =>
      Assert(if self.grammar.line_anchors { LineEnd } else { End })
    92 => {
      guard self.index < self.source.length() else {
        raise PatternError("trailing backslash in regular expression")
      }
      let escaped = self.next_code()
      match escaped {
        49..<=57 if self.grammar.backrefs => {
          let group = escaped - 49
          guard (self.available & (1 << group)) != 0 else {
            raise PatternError("invalid backreference")
          }
          self.backreferences = true
          Reference(group)
        }
        _ if !self.grammar.gnu_escapes => self.literal(escaped)
        60 => Assert(WordBegin)
        62 => Assert(WordEnd)
        98 => Assert(WordBoundary)
        66 => Assert(NotWordBoundary)
        96 => Assert(Begin)
        39 => Assert(End)
        119 => self.make_class([Named(Word)], false)
        87 => self.make_class([Named(Word)], true)
        115 => self.make_class([Named(Space)], false)
        83 => self.make_class([Named(Space)], true)
        _ => self.literal(escaped)
      }
    }
    _ => self.literal(c)
  }
}

///|
fn Parser::literal(self : Parser, code : Int32) -> Tree raise PatternError {
  if self.scalar_sets is Some(sets) {
    let c = code.unsafe_to_char()
    sets.push(ScalarSet::new([Range(c, c)], self.ignore_case, false))
    return Literal(sets.length() - 1)
  }
  guard code <= 255 else {
    raise PatternError("regular expression requires a byte string")
  }
  if self.ignore_case &&
    ((code >= 65 && code <= 90) || (code >= 97 && code <= 122)) {
    let lower = ascii_fold(code)
    Class(Array::makei(256, c => c == lower || c == lower - 32))
  } else {
    Literal(code)
  }
}

///|
fn ascii_fold(code : Int32) -> Int32 {
  if code >= 65 && code <= 90 {
    code + 32
  } else {
    code
  }
}

///|
priv enum CharacterClass {
  Alnum
  Alpha
  Blank
  Cntrl
  Digit
  Graph
  Lower
  Print
  Punct
  Space
  Upper
  Xdigit
  Word
}

///|
fn CharacterClass::parse(
  name : StringView,
  gnu : Bool,
) -> CharacterClass raise PatternError {
  match name {
    "alnum" => Alnum
    "alpha" => Alpha
    "blank" => Blank
    "cntrl" => Cntrl
    "digit" => Digit
    "graph" => Graph
    "lower" => Lower
    "print" => Print
    "punct" => Punct
    "space" => Space
    "upper" => Upper
    "xdigit" => Xdigit
    "word" if !gnu => Word
    _ => raise PatternError("invalid character class name")
  }
}

///|
fn CharacterClass::matches_byte(self : CharacterClass, c : Int32) -> Bool {
  let alpha = (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
  let digit = c >= 48 && c <= 57
  match self {
    Alnum => alpha || digit
    Alpha => alpha
    Blank => c == 9 || c == 32
    Cntrl => c < 32 || c == 127
    Digit => digit
    Graph => c >= 33 && c <= 126
    Lower => c >= 97 && c <= 122
    Print => c >= 32 && c <= 126
    Punct => c >= 33 && c <= 126 && !alpha && !digit
    Space => c == 32 || (c >= 9 && c <= 13)
    Upper => c >= 65 && c <= 90
    Xdigit => digit || (c >= 65 && c <= 70) || (c >= 97 && c <= 102)
    Word => alpha || digit || c == 95
  }
}

///|
fn Parser::next_code(self : Parser) -> Int32 {
  let c = self.source.get_char(self.index).unwrap()
  self.index += c.utf16_len()
  c.to_int()
}

///|
fn Parser::bracket_item(self : Parser) -> ScalarTerm raise PatternError {
  let mut c = self.next_code()
  if c == 92 &&
    self.grammar.bracket_escapes &&
    self.index < self.source.length() {
    c = self.next_code()
  } else if c == 91 &&
    self.index < self.source.length() &&
    (
      (self.code(self.index) == 58 && self.grammar.named_classes) ||
      (self.code(self.index) is (46 | 61) && self.grammar.collating_elements)
    ) {
    let marker = self.next_code()
    let begin = self.index
    while self.index + 1 < self.source.length() &&
          !(self.code(self.index) == marker && self.code(self.index + 1) == 93) {
      self.index += 1
    }
    guard self.index + 1 < self.source.length() else {
      raise PatternError("unterminated bracket element")
    }
    let name = self.source[begin:self.index]
    self.index += 2
    if marker == 58 {
      return Named(CharacterClass::parse(name, self.grammar.gnu_compile))
    }
    guard name.iter().next() is Some(ch) &&
      name.length() == ch.utf16_len() &&
      (self.scalar_sets is Some(_) || ch.to_int() <= 255) else {
      raise PatternError("invalid C-locale collating element")
    }
    if self.scalar_sets is Some(_) && !ch.is_ascii() {
      raise PatternError("Invalid collation character")
    }
    return Range(ch, ch)
  }
  guard self.scalar_sets is Some(_) || c <= 255 else {
    raise PatternError("regular expression requires a byte string")
  }
  let ch = c.unsafe_to_char()
  Range(ch, ch)
}

///|
fn Parser::make_class(
  self : Parser,
  terms : Array[ScalarTerm],
  negated : Bool,
) -> Tree {
  if self.scalar_sets is Some(sets) {
    sets.push(ScalarSet::new(terms, self.ignore_case, negated))
    return Literal(sets.length() - 1)
  }
  let members = Array::make(256, false)
  for term in terms {
    match term {
      Range(a, b) =>
        for c in a.to_int()..<=b.to_int() {
          members[c] = true
        }
      Named(kind) =>
        for i in 0..<256 {
          if kind.matches_byte(i) {
            members[i] = true
          }
        }
    }
  }
  if self.ignore_case {
    for upper in 65..<=90 {
      let present = members[upper] || members[upper + 32]
      members[upper] = present
      members[upper + 32] = present
    }
  }
  Class(if negated { members.map(x => !x) } else { members })
}

///|
fn Parser::bracket(self : Parser) -> Tree raise PatternError {
  let negated = self.index < self.source.length() && self.code(self.index) == 94
  if negated {
    self.index += 1
  }
  if self.grammar.gnu_compile && self.index == self.source.length() {
    raise PatternError("invalid regular expression")
  }
  let terms = []
  while self.index < self.source.length() {
    if self.code(self.index) == 93 && !terms.is_empty() {
      self.index += 1
      return self.make_class(terms, negated)
    }
    if self.grammar.gnu_compile &&
      self.code(self.index) == 45 &&
      !terms.is_empty() &&
      self.index + 1 < self.source.length() &&
      self.code(self.index + 1) != 93 {
      raise PatternError("invalid bracket range")
    }
    let item = self.bracket_item()
    if self.index + 1 < self.source.length() &&
      self.code(self.index) == 45 &&
      self.code(self.index + 1) != 93 {
      self.index += 1
      let right = self.bracket_item()
      guard item is Range(a, _) &&
        right is Range(b, _) &&
        (a <= b || self.grammar.empty_ranges) else {
        raise PatternError("invalid bracket range")
      }
      if self.scalar_sets is Some(_) && (!a.is_ascii() || !b.is_ascii()) {
        raise PatternError("Invalid collation character")
      }
      terms.push(Range(a, b))
    } else {
      terms.push(item)
    }
  }
  raise PatternError("unterminated bracket expression")
}

///|
priv enum Instruction {
  Accept
  Byte(Int32, Int32)
  Any(Int32)
  Class(Array[Bool], Int32)
  Assert(Assertion, Int32)
  Split(Int32, Int32)
  Save(Int32, Int32)
  Reference(Int32, Int32)
  SaveOptional(Int32, Int32)
}

///|
fn Tree::emit(
  self : Tree,
  program : Array[Instruction],
  next : Int32,
  optional~ : Bool = false,
  cloned~ : Bool = false,
) -> Int32 {
  match self {
    Empty => next
    Sequence(parts) => {
      let mut entry = next
      for i = parts.length() - 1; i >= 0; i = i - 1 {
        entry = parts[i].emit(program, entry, cloned~)
      }
      entry
    }
    Choice(branches) => {
      let mut entry = branches[branches.length() - 1].emit(
        program,
        next,
        cloned~,
      )
      for i = branches.length() - 2; i >= 0; i = i - 1 {
        let left = branches[i].emit(program, next, cloned~)
        program.push(Split(left, entry))
        entry = program.length() - 1
      }
      entry
    }
    Repeat(inner, minimum, maximum) => {
      // GNU regcomp.c's duplicate_tree clears optional-subexpression marks in
      // each clone. Preserve nested marks only in the original first copy;
      // a new optional tail may mark its own root capture after cloning.
      let mut entry = next
      match maximum {
        None => {
          let split = program.length()
          program.push(Accept)
          let body = inner.emit(
            program,
            split,
            optional=!cloned,
            cloned=cloned || minimum > 0,
          )
          program[split] = Split(body, next)
          entry = split
        }
        Some(limit) => {
          let bodies : Array[Int32] = []
          for index = limit - minimum - 1; index >= 0; index = index - 1 {
            let body = inner.emit(
              program,
              entry,
              optional=!cloned && index == 0,
              cloned=cloned || minimum > 0 || index > 0,
            )
            bodies.push(body)
            entry = body
          }
          for index = bodies.length() - 1; index >= 0; index = index - 1 {
            let skip = if index == 0 { next } else { bodies[index - 1] }
            program.push(Split(entry, skip))
            entry = program.length() - 1
          }
        }
      }
      for index = minimum - 1; index >= 0; index = index - 1 {
        entry = inner.emit(program, entry, cloned=cloned || index > 0)
      }
      entry
    }
    Capture(group, inner) => {
      program.push(
        if optional {
          SaveOptional(group, next)
        } else {
          Save(group * 2 + 1, next)
        },
      )
      let body = inner.emit(program, program.length() - 1, cloned~)
      program.push(Save(group * 2, body))
      program.length() - 1
    }
    _ => {
      program.push(
        match self {
          Literal(c) => Byte(c, next)
          Any => Any(next)
          Class(members) => Class(members, next)
          Assert(assertion) => Assert(assertion, next)
          Reference(group) => Reference(group, next)
          _ => abort("unreachable regex instruction")
        },
      )
      program.length() - 1
    }
  }
}

///|
fn Tree::is_literal(self : Tree) -> Bool {
  match self {
    Empty | Literal(_) => true
    Sequence(parts) => parts.all(part => part.is_literal())
    _ => false
  }
}

///|
fn Tree::literal_pattern(self : Tree) -> LiteralPattern? {
  let parts = match self {
    Sequence(parts) => parts
    _ => [self]
  }
  let begin = parts[0] is Assert(Begin)
  let end = parts[parts.length() - 1] is Assert(End)
  let text = StringBuilder()
  let left = if begin { 1 } else { 0 }
  let right = parts.length() - (if end { 1 } else { 0 })
  for index in left..<right {
    let part = parts[index]
    guard part.is_literal() else { return None }
    ignore(part.literal_prefix(text))
  }
  Some({ text: text.to_string(), begin, end, })
}

///|
fn Tree::literal_prefix(self : Tree, out : StringBuilder) -> Bool {
  match self {
    Empty => true
    Literal(c) => {
      out.write_char(c.unsafe_to_char())
      true
    }
    Capture(_, inner) => inner.literal_prefix(out)
    Sequence(parts) => {
      for part in parts {
        if !part.literal_prefix(out) {
          return false
        }
      }
      true
    }
    _ => false
  }
}
