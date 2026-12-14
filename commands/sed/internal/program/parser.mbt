///|
pub(all) suberror SedError {
  SedError(String)
}

///|
pub(all) suberror SedLabelError {
  SedLabelError(String)
}

///|
pub(all) suberror ScriptError {
  ScriptError(offset~ : Int32, message~ : String)
  UnclosedGroup(Int32)
}

///|
fn[T] fail(message : String) -> T raise SedError {
  raise SedError(message)
}

///|
pub(all) enum PatternRef {
  Explicit(PreparedPattern)
  Previous
}

///|
pub(all) enum Address {
  Number(Int32)
  Every(Int32, Int32)
  Last
  Search(PatternRef)
}

///|
pub(all) enum RangeEnd {
  At(Address)
  After(Int32)
  NextMultiple(Int32)
  Immediate
}

///|
pub(all) enum RangeState {
  Inactive
  Active(Int32)
  Closed
}

///|
pub fn RangeState::initial(first : Address?) -> RangeState {
  if first is Some(Number(0)) {
    Active(0)
  } else {
    Inactive
  }
}

///|
pub(all) enum Action {
  Print
  List(Int32?)
  Delete
  Quit(Int32?, flush_cycle~ : Bool)
  Number
  Filename
  Clear
  Substitute(PatternRef, Replacement, Bool, Int32, Bool)
  Transliterate(Translation)
  HoldCopy
  HoldAppend
  Get
  GetAppend
  Exchange
  Label(String)
  Jump(Int32)
  TestJump(Int32, Bool)
  Group(Int32)
  EndGroup
  Next
  Join
  PrintFirst
  DeleteFirst
  Append(String)
  Insert(String)
  Change(String)
}

///|
pub(all) struct Command {
  first : Address?
  last : RangeEnd?
  invert : Bool
  mut action : Action
  mut range : RangeState
}

///|
pub(all) enum Mode {
  Gnu
  PosixCorrect
  Posix
}

///|
/// Options in effect when a script operand, -e or -f was encountered.
pub(all) struct Section {
  end : Int32
  extended : Bool
  mode : Mode
  sandbox : Bool
}

///|
priv struct Script {
  source : String
  mut section : Section
  mut index : Int32
}

///|
fn Script::blanks(self : Script) -> Unit {
  while self.index < self.source.length() &&
        self.source[self.index] is (' ' | '\t' | '\r') {
    self.index += 1
  }
}

///|
fn Script::delimited(
  self : Script,
  delimiter : UInt16,
  regex~ : Bool = false,
) -> String raise {
  let result = StringBuilder()
  while self.index < self.section.end && self.source[self.index] != '\n' {
    let c = self.source[self.index]
    self.index += 1
    if c == delimiter {
      return result.to_string()
    }
    if c == '\\' {
      guard self.index < self.section.end else { fail("unterminated escape") }
      let next = self.source[self.index]
      self.index += 1
      // A quoted delimiter belongs to the expression itself. A quoted
      // ampersand on the RHS must still be literal during expansion.
      if next != delimiter || (!regex && next == '&') {
        result.write_char('\\')
      }
      result.write_char(next.to_int().unsafe_to_char())
    } else if regex && c == '[' {
      let end = bracket_end(self.source, self.index).min(self.section.end)
      result.write_view(self.source[self.index - 1:end])
      self.index = end
    } else {
      result.write_char(c.to_int().unsafe_to_char())
    }
  }
  fail("unterminated delimited expression")
}

///|
fn Script::pattern(
  self : Script,
  source : String,
  offset : Int32,
  ignore_case~ : Bool = false,
) -> PatternRef raise {
  if source == "" {
    return Previous
  }
  let normalized = normalize(source, Regex(self.section.mode is Gnu))
  let extended = self.section.extended
  let re = try {
    match self.section.mode {
      Gnu => @bytere.compile(normalized, extended~, ignore_case~)
      mode =>
        @bytere.compile_posix(
          normalized,
          extended~,
          gnu_extensions=mode is PosixCorrect,
          ignore_case~,
        )
    }
  } catch {
    @bytere.PatternError(_) as err =>
      raise ScriptError(offset~, message=err.gnu_message())
    err => raise err
  }
  Explicit(PreparedPattern::new(re, source=normalized, ignore_case~))
}

///|
fn Script::number(self : Script) -> Int32 {
  self.blanks()
  let mut n = 0
  while self.index < self.source.length() &&
        self.source[self.index] is ('0'..<='9') {
    let digit = self.source[self.index].to_int() - 48
    n = if n > (@int.MAX_VALUE - digit) / 10 {
      @int.MAX_VALUE
    } else {
      n * 10 + digit
    }
    self.index += 1
  }
  n
}

///|
fn Script::address(self : Script) -> Address? raise {
  self.blanks()
  if self.index == self.source.length() {
    return None
  }
  let c = self.source[self.index]
  if c == '$' {
    self.index += 1
    return Some(Last)
  }
  if c == '/' || c == '\\' {
    self.index += 1
    let delimiter = if c == '\\' && self.index < self.source.length() {
      self.index += 1
      self.source[self.index - 1]
    } else {
      c
    }
    let pattern = self.delimited(delimiter, regex=true) catch {
      SedError(_) =>
        raise ScriptError(
          offset=self.index,
          message="unterminated address regex",
        )
      err => raise err
    }
    self.blanks()
    let mut ignore_case = false
    while !(self.section.mode is Posix) &&
          self.index < self.source.length() &&
          self.source[self.index] == 'I' {
      ignore_case = true
      self.index += 1
      self.blanks()
    }
    if ignore_case && pattern.is_empty() {
      raise ScriptError(
        offset=self.index,
        message="cannot specify modifiers on empty regexp",
      )
    }
    return Some(Search(self.pattern(pattern, self.index, ignore_case~)))
  }
  if c is ('0'..<='9') {
    let number = self.number()
    self.blanks()
    if !(self.section.mode is Posix) &&
      self.index < self.source.length() &&
      self.source[self.index] == '~' {
      self.index += 1
      let step = self.number()
      if step > 0 {
        return Some(Every(number, step))
      }
    }
    return Some(Number(number))
  }
  None
}

///|
fn Script::range_end(self : Script) -> RangeEnd raise {
  self.blanks()
  if !(self.section.mode is Posix) &&
    self.index < self.source.length() &&
    self.source[self.index] is ('+' | '~') {
    let relative = self.source[self.index] == '+'
    self.index += 1
    let n = self.number()
    return if n == 0 {
      Immediate
    } else if relative {
      After(n)
    } else {
      NextMultiple(n)
    }
  }
  guard self.address() is Some(address) else {
    raise ScriptError(
      offset=(self.index + 1).min(self.section.end),
      message="unexpected `,'",
    )
  }
  At(address)
}

///|
fn Script::label(self : Script) -> String {
  self.blanks()
  let begin = self.index
  while self.index < self.source.length() &&
        !(self.source[self.index]
        is (';' | '\n' | '}' | '#' | ' ' | '\t' | '\r')) {
    self.index += 1
  }
  self.source[begin:self.index].to_owned()
}

///|
fn Script::text(self : Script) -> String raise {
  self.blanks()
  let strict = self.section.mode is Posix
  if self.index >= self.section.end ||
    (strict && self.source[self.index] != '\\') {
    raise ScriptError(
      offset=(self.index + 1).min(self.section.end),
      message="expected \\ after `a', `c' or `i'",
    )
  }
  if self.source[self.index] == '\\' {
    self.index += 1
    if strict && self.index == self.section.end {
      raise ScriptError(offset=self.index, message="incomplete command")
    }
    if self.index == self.source.length() {
      return ""
    }
    if self.source[self.index] == '\n' {
      self.index += 1
    }
  }
  let begin = self.index
  while self.index < self.source.length() {
    let c = self.source[self.index]
    self.index += 1
    if c == '\n' {
      return normalize(self.source[begin:self.index].to_owned(), Text)
    }
    if c == '\\' {
      if strict && self.index == self.section.end {
        raise ScriptError(offset=self.index, message="incomplete command")
      }
      if self.index == self.source.length() {
        return normalize(self.source[begin:self.index - 1].to_owned(), Text) +
          "\n"
      }
      self.index += 1
    }
  }
  normalize(self.source[begin:self.index].to_owned(), Text) + "\n"
}

///|
pub fn compile(
  source : String,
  sections~ : ArrayView[Section] = [],
  complete~ : Bool = true,
) -> Array[Command] raise {
  let mut section = 0
  let parser : Script = {
    source,
    section: sections
    .get(0)
    .unwrap_or({
      end: source.length(),
      extended: false,
      mode: Gnu,
      sandbox: false,
    }),
    index: 0,
  }
  let commands : Array[Command] = []
  let labels : Map[String, Int32] = Map([])
  let jumps : Array[(Int32, String)] = []
  let groups : Array[(Int32, Int32)] = []
  while parser.index < source.length() {
    parser.blanks()
    if parser.index == source.length() {
      break
    }
    if source[parser.index] is (';' | '\n') {
      parser.index += 1
      continue
    }
    if source[parser.index] == '#' {
      while parser.index < source.length() && source[parser.index] != '\n' {
        parser.index += 1
      }
      continue
    }
    while parser.index > parser.section.end {
      section += 1
      parser.section = sections[section]
    }
    let strict = parser.section.mode is Posix
    let sandbox = parser.section.sandbox
    if !strict && source[parser.index] is ('+' | '~') {
      parser.index += 1
      let step = parser.number()
      if step > 0 {
        raise ScriptError(
          offset=parser.index,
          message="invalid usage of +N or ~N as first address",
        )
      }
    }
    let first = parser.address()
    parser.blanks()
    let last = if first is Some(_) &&
      parser.index < source.length() &&
      source[parser.index] == ',' {
      parser.index += 1
      Some(parser.range_end())
    } else {
      None
    }
    parser.blanks()
    let zero_read = last is None &&
      parser.index < source.length() &&
      source[parser.index] == 'r'
    if first is Some(Number(0)) &&
      (strict || (!(last is Some(At(Search(_)))) && !zero_read)) {
      raise ScriptError(
        offset=(parser.index + 1).min(source.length()),
        message="invalid usage of line address 0",
      )
    }
    let invert = parser.index < source.length() && source[parser.index] == '!'
    if invert {
      parser.index += 1
      parser.blanks()
    }
    guard parser.index < parser.section.end else {
      raise ScriptError(offset=parser.index, message="missing command")
    }
    let code = source[parser.index]
    parser.index += 1
    if code == '!' {
      raise ScriptError(offset=parser.index, message="multiple `!'s")
    }
    if strict && code is ('e' | 'F' | 'z' | 'Q' | 'T' | 'R' | 'W') {
      raise ScriptError(
        offset=parser.index,
        message="unknown command: `\{code.to_int().unsafe_to_char()}'",
      )
    }
    if last is Some(_) &&
      (code is ('q' | 'Q') || (strict && code is ('a' | 'i' | 'l' | '=' | 'r'))) {
      raise ScriptError(
        offset=parser.index,
        message="command only uses one address",
      )
    }
    if sandbox && code is ('e' | 'r' | 'R' | 'w' | 'W') {
      raise ScriptError(
        offset=parser.index,
        message="e/r/w commands disabled in sandbox mode",
      )
    }
    let action = match code {
      'p' => Print
      'l' | 'q' | 'Q' => {
        parser.blanks()
        let begin = parser.index
        let mut number = 0
        while !strict &&
              parser.index < source.length() &&
              source[parser.index] is ('0'..<='9') {
          number = number * 10 + source[parser.index].to_int() - 48
          parser.index += 1
        }
        let argument = if begin == parser.index || number == -1 {
          None
        } else {
          Some(number)
        }
        if code == 'l' {
          List(argument)
        } else {
          Quit(argument, flush_cycle=code == 'q')
        }
      }
      'd' => Delete
      'F' => Filename
      'z' => Clear
      '=' => Number
      'h' => HoldCopy
      'H' => HoldAppend
      'g' => Get
      'G' => GetAppend
      'x' => Exchange
      'n' => Next
      'N' => Join
      'P' => PrintFirst
      'D' => DeleteFirst
      ':' => {
        guard first is None else {
          raise ScriptError(
            offset=parser.index,
            message=": doesn't want any addresses",
          )
        }
        let label = parser.label()
        guard label != "" else {
          raise ScriptError(offset=parser.index, message="\":\" lacks a label")
        }
        labels[label] = commands.length()
        Label(label)
      }
      'b' | 't' | 'T' => {
        jumps.push((commands.length(), parser.label()))
        if code == 'b' {
          Jump(0)
        } else {
          TestJump(0, code == 't')
        }
      }
      '{' => {
        groups.push((commands.length(), parser.index))
        Group(0)
      }
      '}' => {
        guard groups.pop() is Some((open, _)) else {
          raise ScriptError(offset=parser.index, message="unexpected `}'")
        }
        guard first is None else {
          raise ScriptError(
            offset=parser.index,
            message="`}' doesn't want any addresses",
          )
        }
        commands[open].action = Group(commands.length())
        EndGroup
      }
      'a' => Append(parser.text())
      'i' => Insert(parser.text())
      'c' => Change(parser.text())
      'y' => {
        guard parser.index < parser.section.end else {
          raise ScriptError(
            offset=parser.index,
            message="unterminated `y' command",
          )
        }
        let delimiter = source[parser.index]
        guard delimiter != '\n' && delimiter < 128 else {
          fail("invalid transliteration delimiter")
        }
        parser.index += 1
        let (from, to) = (
          parser.delimited(delimiter),
          parser.delimited(delimiter),
        ) catch {
          SedError(_) =>
            raise ScriptError(
              offset=parser.index,
              message="unterminated `y' command",
            )
          err => raise err
        }
        let table = Translation::new(from, to, delimiter) catch {
          SedError(message) => raise ScriptError(offset=parser.index, message~)
        }
        Transliterate(table)
      }
      's' => {
        guard parser.index < parser.section.end else {
          raise ScriptError(
            offset=parser.index,
            message="unterminated `s' command",
          )
        }
        let delimiter = source[parser.index]
        if delimiter == '\\' || delimiter == '\n' {
          fail("invalid substitution delimiter")
        }
        parser.index += 1
        let (pattern, replacement) = (
          parser.delimited(delimiter, regex=true),
          parser.delimited(delimiter),
        ) catch {
          SedError(_) =>
            raise ScriptError(
              offset=parser.index,
              message="unterminated `s' command",
            )
          err => raise err
        }
        let mut global = false
        let mut print = false
        let mut occurrence = 0
        let mut eval = false
        let mut ignore_case = false
        let mut multiline = false
        while parser.index < source.length() &&
              !(source[parser.index] is (';' | '\n' | '}' | '#' | '\r')) {
          let flag = source[parser.index]
          parser.index += 1
          match flag {
            ' ' | '\t' => ()
            'e' if sandbox && !strict => eval = true
            'w' if sandbox =>
              raise ScriptError(
                offset=parser.index,
                message="e/r/w commands disabled in sandbox mode",
              )
            'i' | 'I' if !strict => ignore_case = true
            'm' | 'M' if !strict => multiline = true
            'g' => {
              guard !global else {
                raise ScriptError(
                  offset=parser.index,
                  message="multiple `g' options to `s' command",
                )
              }
              global = true
            }
            'p' => {
              guard !print else {
                raise ScriptError(
                  offset=parser.index,
                  message="multiple `p' options to `s' command",
                )
              }
              print = true
            }
            '0'..<='9' => {
              guard occurrence == 0 else {
                raise ScriptError(
                  offset=parser.index,
                  message="multiple number options to `s' command",
                )
              }
              let begin = parser.index - 1
              while parser.index < source.length() &&
                    source[parser.index] >= '0' &&
                    source[parser.index] <= '9' {
                parser.index += 1
              }
              occurrence = @string.parse_int(source[begin:parser.index])
              if occurrence == 0 {
                raise ScriptError(
                  offset=parser.index,
                  message="number option to `s' command may not be zero",
                )
              }
            }
            _ =>
              raise ScriptError(
                offset=parser.index,
                message="unknown option to `s'",
              )
          }
        }
        let end = if parser.index == source.length() {
          parser.index
        } else if source[parser.index] is (';' | '\n') {
          parser.index + 1
        } else if source[parser.index] == '\r' &&
          parser.index + 1 < source.length() &&
          source[parser.index + 1] == '\n' {
          parser.index + 2
        } else {
          parser.index
        }
        if pattern.is_empty() && (ignore_case || multiline) {
          raise ScriptError(
            offset=end,
            message="cannot specify modifiers on empty regexp",
          )
        }
        let re = parser.pattern(pattern, end, ignore_case~)
        let replacement = Replacement::parse(
          replacement,
          mode=parser.section.mode,
        )
        if re is Explicit(prepared) {
          prepared.prepare_substitution(replacement) catch {
            SedError(message) => raise ScriptError(offset=end, message~)
          }
        }
        if eval {
          raise ScriptError(
            offset=end,
            message="e/r/w commands disabled in sandbox mode",
          )
        }
        if multiline {
          fail("unsupported substitution flag")
        }
        Substitute(re, replacement, global, occurrence, print)
      }
      'e' | 'r' | 'R' | 'w' | 'W' | 'v' | 'L' if !strict =>
        fail(
          "unsupported sed command: " +
          code.to_int().unsafe_to_char().to_string(),
        )
      _ =>
        raise ScriptError(
          offset=parser.index,
          message="unknown command: `\{code.to_int().unsafe_to_char()}'",
        )
    }
    if !(code is ('{' | '}' | 'a' | 'i' | 'c')) {
      parser.blanks()
      if parser.index < source.length() &&
        !(source[parser.index] is (';' | '\n' | '#' | '}')) {
        raise ScriptError(
          offset=parser.index + 1,
          message="extra characters after command",
        )
      }
    }
    commands.push({
      first,
      last,
      invert,
      action,
      range: RangeState::initial(first),
    })
  }
  if !complete {
    return commands
  }
  if groups.last() is Some((_, offset)) {
    raise UnclosedGroup(offset)
  }
  for (index, name) in jumps {
    let target = if name == "" {
      commands.length()
    } else {
      guard labels.get(name) is Some(target) else {
        raise SedLabelError("can't find label for jump to `" + name + "'")
      }
      target
    }
    commands[index].action = match commands[index].action {
      TestJump(_, positive) => TestJump(target, positive)
      _ => Jump(target)
    }
  }
  commands
}
