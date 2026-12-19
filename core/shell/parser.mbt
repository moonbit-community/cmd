///|
priv struct Parser {
  tokens : Array[Token]
  mut pos : Int32
}

///|
fn Parser::peek(self : Parser) -> Token? {
  self.tokens.get(self.pos)
}

///|
fn word_literal(word : Word) -> String? {
  match word.parts {
    [Text(value)] => Some(value)
    _ => None
  }
}

///|
fn Parser::peek_word(self : Parser) -> String? {
  match self.peek() {
    Some(WordToken(word)) => word_literal(word)
    _ => None
  }
}

///|
fn Parser::skip_sequences(self : Parser) -> Unit {
  while self.peek() == Some(Sequence) {
    self.pos += 1
  }
}

///|
fn Parser::take_word(self : Parser) -> Word raise ParseIssue {
  guard self.peek() is Some(WordToken(word)) else {
    raise self.expected("expected a word")
  }
  self.pos += 1
  word
}

///|
fn Parser::take_reserved(
  self : Parser,
  value : String,
) -> Unit raise ParseIssue {
  if self.peek_word() != Some(value) {
    raise self.expected("expected '\{value}'")
  }
  self.pos += 1
}

///|
fn Parser::parse_command(self : Parser) -> Command raise ParseIssue {
  match self.peek_word() {
    Some("then" | "else" | "elif" | "fi" | "do" | "done" | "in" | "esac") as word =>
      raise InvalidSyntax("unexpected reserved word '\{word.unwrap()}'")
    _ => ()
  }
  let words : Array[Word] = []
  let redirects : Array[Redirect] = []
  let mut keep = true
  while keep {
    match self.peek() {
      Some(WordToken(word)) => {
        words.push(word)
        self.pos += 1
      }
      Some(RedirectIn) => {
        self.pos += 1
        redirects.push(InputFile(self.take_word()))
      }
      Some(RedirectHereDoc(value, expand)) => {
        self.pos += 1
        redirects.push(HereDocument(value, expand))
      }
      Some(RedirectOut) => {
        self.pos += 1
        redirects.push(OutputFile(self.take_word(), false, false))
      }
      Some(RedirectAppend) => {
        self.pos += 1
        redirects.push(OutputFile(self.take_word(), true, false))
      }
      Some(RedirectError) => {
        self.pos += 1
        redirects.push(OutputFile(self.take_word(), false, true))
      }
      Some(RedirectErrorAppend) => {
        self.pos += 1
        redirects.push(OutputFile(self.take_word(), true, true))
      }
      Some(RedirectCopy(descriptor)) => {
        self.pos += 1
        redirects.push(CopyDescriptor(descriptor, self.take_word()))
      }
      _ => keep = false
    }
  }
  if words.is_empty() && redirects.is_empty() {
    raise self.expected("expected a command")
  }
  { words, redirects, }
}

///|
fn Parser::parse_pipeline(self : Parser) -> Pipeline raise ParseIssue {
  let commands : Array[Command] = [self.parse_command()]
  while self.peek() == Some(Pipe) {
    self.pos += 1
    self.skip_sequences()
    commands.push(self.parse_command())
  }
  { commands, }
}

///|
fn Parser::parse_until(
  self : Parser,
  stop : Array[String],
) -> Array[Job] raise ParseIssue {
  let jobs : Array[Job] = []
  let mut connector = Always
  self.skip_sequences()
  while self.pos < self.tokens.length() {
    match self.peek() {
      Some(RParen) | Some(RBrace) | Some(CaseEnd) => {
        if connector is (OnSuccess | OnFailure) {
          raise InvalidSyntax("unexpected closing token after logical operator")
        }
        break
      }
      _ => ()
    }
    match self.peek_word() {
      Some(word) if stop.contains(word) => {
        if connector is (OnSuccess | OnFailure) {
          raise InvalidSyntax(
            "unexpected reserved word '\{word}' after logical operator",
          )
        }
        break
      }
      _ => ()
    }
    jobs.push({ connector, statement: self.parse_statement(), })
    match self.peek() {
      Some(AndIf) => {
        connector = OnSuccess
        self.pos += 1
        self.skip_sequences()
        if self.peek() is None {
          raise IncompleteSyntax("incomplete: expected a command after &&")
        }
      }
      Some(OrIf) => {
        connector = OnFailure
        self.pos += 1
        self.skip_sequences()
        if self.peek() is None {
          raise IncompleteSyntax("incomplete: expected a command after ||")
        }
      }
      Some(Sequence) => {
        connector = Always
        self.skip_sequences()
      }
      Some(RParen) | Some(RBrace) | Some(CaseEnd) | None => break
      _ => raise InvalidSyntax("unexpected token after command")
    }
  }
  jobs
}

///|
fn Parser::parse_required(
  self : Parser,
  stop : Array[String],
) -> Array[Job] raise ParseIssue {
  let jobs = self.parse_until(stop)
  if jobs.is_empty() {
    raise self.expected("unexpected empty command list")
  }
  jobs
}

///|
fn Parser::parse_if(self : Parser) -> Statement raise ParseIssue {
  self.take_reserved("if")
  let condition = self.parse_required(["then"])
  self.take_reserved("then")
  let then_body = self.parse_required(["else", "fi"])
  let else_body = if self.peek_word() == Some("else") {
    self.pos += 1
    self.parse_required(["fi"])
  } else {
    []
  }
  self.take_reserved("fi")
  IfStatement(condition, then_body, else_body)
}

///|
fn Parser::parse_case(self : Parser) -> Statement raise ParseIssue {
  self.take_reserved("case")
  let subject = self.take_word()
  self.take_reserved("in")
  self.skip_sequences()
  let arms : Array[CaseArm] = []
  while self.peek_word() != Some("esac") {
    if self.peek() == Some(LParen) {
      self.pos += 1
    }
    let patterns : Array[Word] = []
    while self.peek() != Some(RParen) {
      patterns.push(self.take_word())
      if self.peek() == Some(Pipe) {
        self.pos += 1
      } else if self.peek() != Some(RParen) {
        raise self.expected("expected ')' in case")
      }
    }
    self.pos += 1
    let body = self.parse_until(["esac"])
    arms.push({ patterns, body, })
    if self.peek() == Some(CaseEnd) {
      self.pos += 1
      self.skip_sequences()
    } else {
      break
    }
  }
  self.take_reserved("esac")
  CaseStatement(subject, arms)
}

///|
fn Parser::parse_for(self : Parser) -> Statement raise ParseIssue {
  self.take_reserved("for")
  let name = match word_literal(self.take_word()) {
    Some(value) => value
    _ => raise InvalidSyntax("for variable must be a name")
  }
  if !valid_name(name) {
    raise InvalidSyntax("for variable must be a name")
  }
  let words : Array[Word] = []
  if self.peek_word() == Some("in") {
    self.pos += 1
    while self.peek() is Some(WordToken(_)) {
      words.push(self.take_word())
    }
  } else {
    words.push({ parts: [AllArgs(true, false)], preserve_empty: false, })
  }
  self.skip_sequences()
  self.take_reserved("do")
  let body = self.parse_required(["done"])
  self.take_reserved("done")
  ForStatement(name, words, body)
}

///|
fn Parser::parse_loop(
  self : Parser,
  until : Bool,
) -> Statement raise ParseIssue {
  self.take_reserved(if until { "until" } else { "while" })
  let condition = self.parse_required(["do"])
  self.take_reserved("do")
  let body = self.parse_required(["done"])
  self.take_reserved("done")
  LoopStatement(condition, body, until)
}

///|
fn Parser::parse_statement(self : Parser) -> Statement raise ParseIssue {
  match self.peek_word() {
    Some("if") => self.parse_if()
    Some("case") => self.parse_case()
    Some("for") => self.parse_for()
    Some("while") => self.parse_loop(false)
    Some("until") => self.parse_loop(true)
    Some("then" | "else" | "elif" | "fi" | "do" | "done" | "in" | "esac") as word =>
      raise InvalidSyntax("unexpected reserved word '\{word.unwrap()}'")
    Some(name) if self.pos + 2 < self.tokens.length() &&
      self.tokens[self.pos + 1] == LParen &&
      self.tokens[self.pos + 2] == RParen => {
      self.pos += 3
      self.skip_sequences()
      if self.peek() != Some(LBrace) {
        raise self.expected("expected function body")
      }
      self.pos += 1
      let body = self.parse_required([])
      if self.peek() != Some(RBrace) {
        raise IncompleteSyntax("unterminated function body")
      }
      self.pos += 1
      FunctionStatement(name, body)
    }
    None =>
      match self.peek() {
        Some(LParen) => {
          self.pos += 1
          let body = self.parse_required([])
          if self.peek() != Some(RParen) {
            raise IncompleteSyntax("unterminated subshell")
          }
          self.pos += 1
          GroupStatement(body, true)
        }
        Some(LBrace) => {
          self.pos += 1
          let body = self.parse_required([])
          if self.peek() != Some(RBrace) {
            raise IncompleteSyntax("unterminated group")
          }
          self.pos += 1
          GroupStatement(body, false)
        }
        _ => Pipeline(self.parse_pipeline())
      }
    _ => Pipeline(self.parse_pipeline())
  }
}

///|
fn command_substitution_closes(source : String) -> Bool raise ParseIssue {
  // Reserved words are contextual: a case pattern consumes its own ')'.
  // Reuse the grammar instead of treating every unquoted ')' as a close.
  let parser : Parser = { tokens: lex_input(source), pos: 0, }
  ignore(parser.parse_until([])) catch {
    IncompleteSyntax(_) => return false
    issue => raise issue
  }
  parser.pos == parser.tokens.length() - 1 && parser.peek() == Some(RParen)
}

///|
fn parse_input(
  script : String,
  eof~ : Bool = true,
) -> Array[Job] raise ParseIssue {
  let parser : Parser = { tokens: lex_input(script, eof~), pos: 0, }
  let jobs = parser.parse_until([])
  if parser.pos != parser.tokens.length() {
    raise InvalidSyntax("unexpected closing token")
  }
  jobs
}

///|
fn Parser::expected(self : Parser, message : String) -> ParseIssue {
  if self.peek() is None {
    IncompleteSyntax("incomplete: " + message)
  } else {
    InvalidSyntax(message)
  }
}

///|
fn parse(script : String) -> Array[Job] raise ShellError {
  parse_input(script) catch {
    issue => raise issue.shell_error()
  }
}
