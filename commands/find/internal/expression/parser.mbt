///|
pub(all) suberror ParseError {
  ParseError(String)
}

///|
pub(all) enum Comparison {
  Exact
  Less
  Greater
}

///|
pub(all) enum Output {
  Stdout
  Stderr
  File(Int32)
}

///|
pub(all) enum PrintStyle {
  Path(zero~ : Bool)
  Formatted(Array[FormatPart])
}

///|
pub(all) enum Action {
  Write(Output, PrintStyle)
  Exec(Array[String], Int32?)
  Delete
  Quit
}

///|
pub(all) enum Expression {
  Always(Bool)
  Name(@fswalk.Glob)
  Path(@fswalk.Glob)
  Kind(Char)
  Empty
  Size(Comparison, UInt64, UInt64)
  TimeAge(@fsops.TimestampKind, TimeTest)
  Newer(@fsops.TimestampKind, @fsops.FileTimestamp)
  Used(TimeTest)
  Readable
  Writable
  Executable
  XKind(Char)
  Action(Action)
  Prune
  Not(Expression)
  And(Expression, Expression)
  Or(Expression, Expression)
}

///|
pub(all) struct Parser {
  tokens : Array[String]
  open_output : async (String) -> Output
  read_reference : async (@fsops.TimestampKind, String) -> @fsops.FileTimestamp
  mut files_from : String?
  mut last_predicate : String
  path_exists : async (String) -> Bool
  now : @fsops.FileTimestamp
  mut pos : Int32
  mut min_depth : Int32
  mut max_depth : Int32
  mut depth_first : Bool
  mut explicit_depth : Bool
  actions : Array[Action]
}

///|
fn Parser::peek(self : Parser) -> String? {
  self.tokens.get(self.pos)
}

///|
fn Parser::take(self : Parser) -> String raise ParseError {
  guard self.tokens.get(self.pos) is Some(token) else {
    raise ParseError("missing expression argument")
  }
  self.pos += 1
  token
}

///|
fn glob_regex(source : String, insensitive~ : Bool = false) -> @fswalk.Glob {
  @fswalk.Glob::compile(source, insensitive~)
}

///|
fn parse_depth(text : String, option : String) -> Int32 raise ParseError {
  let value = @string.parse_int(text) catch {
    _ => raise ParseError("invalid \{option}: '\{text}'")
  }
  if value < 0 {
    raise ParseError("invalid \{option}: '\{text}'")
  }
  value
}

///|
fn parse_comparison(text : String) -> (Comparison, String) {
  if text.has_prefix("+") {
    (Greater, text[1:].to_owned())
  } else if text.has_prefix("-") {
    (Less, text[1:].to_owned())
  } else {
    (Exact, text)
  }
}

///|
fn parse_size(text : String) -> (Comparison, UInt64, UInt64) raise ParseError {
  if text == "" {
    raise ParseError("invalid null argument to -size")
  }
  let (comparison, raw) = parse_comparison(text)
  let chars : Array[Char] = raw.iter().collect()
  let (end, unit) = match chars.last() {
    Some('b') => (chars.length() - 1, 512UL)
    Some('c') => (chars.length() - 1, 1UL)
    Some('w') => (chars.length() - 1, 2UL)
    Some('k' | 'K') => (chars.length() - 1, 1024UL)
    Some('M') => (chars.length() - 1, 1048576UL)
    Some('G') => (chars.length() - 1, 1073741824UL)
    Some('0'..<='9') => (chars.length(), 512UL)
    Some(suffix) => raise ParseError("invalid -size type `\{suffix}'")
    None => raise ParseError("Invalid argument `\{text}' to -size")
  }
  let mut index = 0
  while index < end &&
        chars[index] is (' ' | '\t' | '\n' | '\r' | '\u000b' | '\u000c') {
    index += 1
  }
  if index < end && chars[index] == '+' {
    index += 1
  }
  if index == end {
    raise ParseError("Invalid argument `\{text}' to -size")
  }
  let mut value = 0UL
  while index < end {
    guard chars[index] is ('0'..<='9') else {
      raise ParseError("Invalid argument `\{text}' to -size")
    }
    let digit = (chars[index].to_int() - 0x30).to_uint64()
    if value > (0xffffffffffffffffUL - digit) / 10UL {
      raise ParseError("Invalid argument `\{text}' to -size")
    }
    value = value * 10UL + digit
    index += 1
  }
  (comparison, value, unit)
}

///|
pub fn size_units(bytes : Int64, unit : UInt64) -> UInt64 {
  let bytes = bytes.reinterpret_as_uint64()
  bytes / unit + (if bytes % unit == 0UL { 0UL } else { 1UL })
}

///|
fn timestamp_kind(code : Char) -> @fsops.TimestampKind raise ParseError {
  match code {
    'a' => AccessTime
    'c' => StatusChangeTime
    'm' => ModificationTime
    _ => raise ParseError("invalid timestamp selector: '\{code}'")
  }
}

///|
fn Parser::action(self : Parser, action : Action) -> Expression {
  self.actions.push(action)
  Action(action)
}

///|
fn Parser::operand(self : Parser, option : String) -> String raise ParseError {
  guard self.peek() is Some(_) else {
    raise ParseError("missing argument to `\{option}'")
  }
  self.take()
}

///|
// -files0-from supplies starting points but contributes no predicate, even
// between an operator and its operand. Predicate arguments may use this name.
fn Parser::peek_expression(self : Parser) -> String? raise ParseError {
  while self.peek() == Some("-files0-from") {
    self.pos += 1
    self.files_from = Some(self.operand("-files0-from"))
    self.last_predicate = "-files0-from"
  }
  self.peek()
}

///|
async fn Parser::newer(
  self : Parser,
  field : @fsops.TimestampKind,
  reference : @fsops.TimestampKind,
) -> Expression {
  let path = self.operand(self.last_predicate)
  Newer(field, (self.read_reference)(reference, path))
}

///|
async fn Parser::parse_primary(self : Parser) -> Expression {
  guard self.peek_expression() is Some(token) else {
    raise ParseError("expected an expression after '\{self.last_predicate}'")
  }
  if !(token.has_prefix("-") || token is ("(" | ")" | "!")) {
    let hint = if (self.path_exists)(token) {
      "\nfind: possible unquoted pattern after predicate `\{self.last_predicate}'?"
    } else {
      ""
    }
    raise ParseError("paths must precede expression: `\{token}'" + hint)
  }
  self.pos += 1
  self.last_predicate = token
  if token.has_prefix("-newer") && token.length() == 8 {
    let source = timestamp_kind(token.get_char(6).unwrap())
    let reference = timestamp_kind(token.get_char(7).unwrap())
    return self.newer(source, reference)
  }
  match token {
    "(" => {
      if self.peek_expression() == Some(")") {
        raise ParseError(
          "invalid expression; empty parentheses are not allowed.",
        )
      }
      let expression = self.parse_or()
      if self.take() != ")" {
        raise ParseError("expected ')'")
      }
      expression
    }
    "-and" | "-a" | "-o" | "-or" =>
      raise ParseError(
        "invalid expression; you have used a binary operator '\{token}' with nothing before it.",
      )
    "!" | "-not" => Not(self.parse_primary())
    "-name" | "-iname" =>
      Name(glob_regex(self.take(), insensitive=token == "-iname"))
    "-path" | "-wholename" | "-ipath" | "-iwholename" =>
      Path(
        glob_regex(
          self.take(),
          insensitive=token == "-ipath" || token == "-iwholename",
        ),
      )
    "-type" => {
      let kind = self.take()
      if kind.length() != 1 ||
        !(kind[0] is ('f' | 'd' | 'l' | 'p' | 's' | 'b' | 'c')) {
        raise ParseError("invalid file type: '\{kind}'")
      }
      Kind(kind.get_char(0).unwrap())
    }
    "-empty" => Empty
    "-size" => {
      let (comparison, value, unit) = parse_size(self.take())
      Size(comparison, value, unit)
    }
    "-mtime" =>
      TimeAge(ModificationTime, parse_time_test(self.take(), self.now, 86400L))
    "-mmin" =>
      TimeAge(ModificationTime, parse_time_test(self.take(), self.now, 60L))
    "-atime" =>
      TimeAge(AccessTime, parse_time_test(self.take(), self.now, 86400L))
    "-amin" => TimeAge(AccessTime, parse_time_test(self.take(), self.now, 60L))
    "-ctime" =>
      TimeAge(StatusChangeTime, parse_time_test(self.take(), self.now, 86400L))
    "-cmin" =>
      TimeAge(StatusChangeTime, parse_time_test(self.take(), self.now, 60L))
    "-newer" => self.newer(ModificationTime, ModificationTime)
    "-anewer" => self.newer(AccessTime, ModificationTime)
    "-cnewer" => self.newer(StatusChangeTime, ModificationTime)
    "-used" => Used(parse_time_test(self.take(), self.now, 86400L, used=true))
    "-readable" => Readable
    "-writable" => Writable
    "-executable" => Executable
    "-xtype" => {
      let kind = self.take()
      if kind.length() != 1 ||
        !(kind[0] is ('f' | 'd' | 'l' | 'p' | 's' | 'b' | 'c')) {
        raise ParseError("invalid file type: '\{kind}'")
      }
      XKind(kind.get_char(0).unwrap())
    }
    "-depth" | "-d" => {
      self.depth_first = true
      self.explicit_depth = true
      Always(true)
    }
    "-prune" => Prune
    "-maxdepth" => {
      self.max_depth = parse_depth(self.take(), "maximum depth")
      Always(true)
    }
    "-mindepth" => {
      self.min_depth = parse_depth(self.take(), "minimum depth")
      Always(true)
    }
    "-print" | "-print0" =>
      self.action(Write(Stdout, Path(zero=token == "-print0")))
    "-fprint" | "-fprint0" => {
      let output = (self.open_output)(self.operand(token))
      self.action(Write(output, Path(zero=token == "-fprint0")))
    }
    "-printf" =>
      self.action(Write(Stdout, Formatted(parse_format(self.operand(token)))))
    "-fprintf" => {
      let path = self.operand(token)
      guard self.peek() is Some(_) else {
        raise ParseError("invalid argument `\{path}' to `-fprintf'")
      }
      let format = self.take()
      let output = (self.open_output)(path)
      self.action(Write(output, Formatted(parse_format(format))))
    }
    "-quit" => self.action(Quit)
    "-exec" => {
      let command : Array[String] = []
      while self.peek() is Some(next) &&
            next != ";" &&
            !(next == "+" && command.last() == Some("{}")) {
        command.push(self.take())
      }
      if command.is_empty() || self.peek() is None {
        raise ParseError("-exec: missing command or terminator")
      }
      let terminator = self.take()
      if terminator == "+" &&
        (
          command.last() != Some("{}") ||
          command.filter(v => v.contains("{}")).length() != 1
        ) {
        raise ParseError("-exec ... + requires one trailing '{}' placeholder")
      }
      self.action(
        Exec(
          command,
          if terminator == "+" {
            Some(self.actions.length())
          } else {
            None
          },
        ),
      )
    }
    "-delete" => {
      self.depth_first = true
      self.action(Delete)
    }
    "-true" => Always(true)
    "-false" => Always(false)
    _ => raise ParseError("unknown predicate `\{token}'")
  }
}

///|
fn starts_primary(token : String?) -> Bool {
  match token {
    Some(")" | "-o" | "-or") | None => false
    _ => true
  }
}

///|
async fn Parser::parse_and(self : Parser) -> Expression {
  let mut expression = self.parse_primary()
  while starts_primary(self.peek_expression()) {
    if self.peek() == Some("-a") || self.peek() == Some("-and") {
      self.last_predicate = self.take()
    }
    expression = And(expression, self.parse_primary())
  }
  expression
}

///|
async fn Parser::parse_or(self : Parser) -> Expression {
  let mut expression = self.parse_and()
  while self.peek_expression() is Some("-o" | "-or") {
    self.last_predicate = self.take()
    expression = Or(expression, self.parse_and())
  }
  expression
}

///|
pub async fn Parser::parse(self : Parser) -> Expression {
  if self.peek_expression() is None {
    return Always(true)
  }
  let expr = self.parse_or()
  if self.pos != self.tokens.length() {
    raise ParseError("unexpected expression token")
  }
  expr
}
