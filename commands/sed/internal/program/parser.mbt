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
  Last
  Search(PatternRef)
}

///|
pub(all) enum Action {
  Print
  List(Int32)
  Delete
  Quit(Int32, flush_cycle~ : Bool)
  Number
  Filename
  Clear
  Substitute(PatternRef, String, Bool, Int32, Bool)
  Transliterate(Translation)
  HoldCopy
  HoldAppend
  Get
  GetAppend
  Exchange
  Label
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
  last : Address?
  invert : Bool
  mut action : Action
  mut inside : Bool
  mut closed : Bool
}

///|
priv struct Script {
  source : String
  extended : Bool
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
fn Script::delimited(self : Script, delimiter : UInt16) -> String raise {
  let result = StringBuilder()
  while self.index < self.source.length() {
    let c = self.source[self.index]
    self.index += 1
    if c == delimiter {
      return result.to_string()
    }
    if c == '\\' {
      guard self.index < self.source.length() else {
        fail("unterminated escape")
      }
      let next = self.source[self.index]
      self.index += 1
      result.write_char('\\')
      result.write_char(next.to_int().unsafe_to_char())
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
  ignore_case~ : Bool = false,
) -> PatternRef raise {
  if source == "" {
    return Previous
  }
  let normalized = StringBuilder()
  let mut index = 0
  while index < source.length() {
    if source[index] == '\\' && index + 1 < source.length() {
      if source[index + 1] == 'n' {
        normalized.write_char('\n')
      } else {
        normalized.write_char('\\')
        normalized.write_char(source[index + 1].to_int().unsafe_to_char())
      }
      index += 2
    } else {
      normalized.write_char(source[index].to_int().unsafe_to_char())
      index += 1
    }
  }
  let re = @bytere.compile(
    normalized.to_string(),
    extended=self.extended,
    ignore_case~,
  )
  Explicit(PreparedPattern::new(re))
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
  if c == '/' {
    self.index += 1
    return Some(Search(self.pattern(self.delimited('/'))))
  }
  if c >= '0' && c <= '9' {
    let start = self.index
    while self.index < self.source.length() &&
          self.source[self.index] >= '0' &&
          self.source[self.index] <= '9' {
      self.index += 1
    }
    let number = @string.parse_int(self.source[start:self.index])
    return Some(Number(number))
  }
  None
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
  guard self.index < self.source.length() else {
    fail("expected text after command")
  }
  if self.source[self.index] == '\\' {
    self.index += 1
    if self.index == self.source.length() {
      return ""
    }
    if self.source[self.index] == '\n' {
      self.index += 1
    }
  }
  let result = StringBuilder()
  while self.index < self.source.length() {
    let c = self.source[self.index]
    self.index += 1
    if c == '\n' {
      break
    }
    if c == '\\' && self.index == self.source.length() {
      break
    }
    if c == '\\' && self.index < self.source.length() {
      let next = self.source[self.index]
      self.index += 1
      result.write_char(
        match next {
          'n' => '\n'
          't' => '\t'
          'r' => '\r'
          _ => next.to_int().unsafe_to_char()
        },
      )
    } else {
      result.write_char(c.to_int().unsafe_to_char())
    }
  }
  result.write_char('\n')
  result.to_string()
}

///|
pub fn compile(
  source : String,
  extended : Bool,
  list_width~ : Int32 = 70,
  sandbox_from? : Int32,
  complete~ : Bool = true,
) -> Array[Command] raise {
  let parser : Script = { source, extended, index: 0, }
  let commands : Array[Command] = []
  let labels : Map[String, Int32] = Map([])
  let jumps : Array[(Int32, String)] = []
  let groups : Array[Int32] = []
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
    let first = parser.address()
    parser.blanks()
    let last = if parser.index < source.length() && source[parser.index] == ',' {
      parser.index += 1
      let address = parser.address()
      guard address is Some(_) else { fail("missing range end") }
      address
    } else {
      None
    }
    parser.blanks()
    let zero_read = last is None &&
      parser.index < source.length() &&
      source[parser.index] == 'r'
    if (first is Some(Number(0)) && !(last is Some(Search(_))) && !zero_read) ||
      last is Some(Number(0)) {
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
    guard parser.index < source.length() else { fail("missing command") }
    let code = source[parser.index]
    let sandbox = sandbox_from is Some(start) && parser.index >= start
    parser.index += 1
    if sandbox && code is ('e' | 'r' | 'R' | 'w' | 'W') {
      raise ScriptError(
        offset=parser.index,
        message="e/r/w commands disabled in sandbox mode",
      )
    }
    let action = match code {
      'p' => Print
      'l' | 'q' | 'Q' => {
        if code != 'l' && last is Some(_) {
          raise ScriptError(
            offset=parser.index,
            message="command only uses one address",
          )
        }
        parser.blanks()
        let begin = parser.index
        let mut number = 0
        while parser.index < source.length() &&
              source[parser.index] is ('0'..<='9') {
          number = number * 10 + source[parser.index].to_int() - 48
          parser.index += 1
        }
        let default = begin == parser.index || number == -1
        if code == 'l' {
          List(if default { list_width } else { number })
        } else {
          Quit(if default { 0 } else { number & 255 }, flush_cycle=code == 'q')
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
        guard first is None else { fail(": accepts no addresses") }
        let label = parser.label()
        guard label != "" else { fail("\":\" lacks a label") }
        labels[label] = commands.length()
        Label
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
        groups.push(commands.length())
        Group(0)
      }
      '}' => {
        guard first is None && !invert else { fail("} accepts no addresses") }
        guard groups.pop() is Some(open) else { fail("unexpected `}'") }
        commands[open].action = Group(commands.length() + 1)
        EndGroup
      }
      'a' => Append(parser.text())
      'i' => Insert(parser.text())
      'c' => Change(parser.text())
      'y' => {
        guard parser.index < source.length() else {
          fail("unterminated `y' command")
        }
        let delimiter = source[parser.index]
        guard delimiter != '\n' && delimiter < 128 else {
          fail("invalid transliteration delimiter")
        }
        parser.index += 1
        let from = parser.delimited(delimiter)
        let to = parser.delimited(delimiter)
        Transliterate(Translation::new(from, to, delimiter))
      }
      's' => {
        guard parser.index < source.length() else {
          fail("missing substitution delimiter")
        }
        let delimiter = source[parser.index]
        if delimiter == '\\' || delimiter == '\n' {
          fail("invalid substitution delimiter")
        }
        parser.index += 1
        let (pattern, replacement) = (
          parser.delimited(delimiter),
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
            'e' if sandbox => eval = true
            'w' if sandbox =>
              raise ScriptError(
                offset=parser.index,
                message="e/r/w commands disabled in sandbox mode",
              )
            'i' | 'I' => ignore_case = true
            'm' | 'M' => multiline = true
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
        let re = parser.pattern(pattern, ignore_case~)
        for r = 0; r + 1 < replacement.length(); {
          if replacement[r] != '\\' {
            continue r + 1
          }
          let backref = replacement[r + 1]
          if re is Explicit(prepared) &&
            backref is ('1'..<='9') &&
            backref.to_int() - 48 > prepared.pattern.group_count() {
            let n = backref.to_int() - 48
            raise ScriptError(
              offset=end,
              message="invalid reference \\\{n} on `s' command's RHS",
            )
          }
          continue r + 2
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
      _ =>
        fail(
          "unsupported sed command: " +
          code.to_int().unsafe_to_char().to_string(),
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
      inside: first is Some(Number(0)),
      closed: false,
    })
  }
  if !complete {
    return commands
  }
  guard groups.is_empty() else { fail("unmatched `{'") }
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
