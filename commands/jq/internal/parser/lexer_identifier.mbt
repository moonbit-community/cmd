///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Lex an identifier or keyword
fn Lexer::lex_identifier(self : Lexer) -> Unit {
  let start = self.pos
  self.scan_name()
  let text = self.input[start:self.pos].to_owned()
  match text {
    "true" => self.add_token(TTrue)
    "false" => self.add_token(TFalse)
    "null" => self.add_token(TNull)
    "and" => self.add_token(TAnd)
    "or" => self.add_token(TOr)
    "not" => self.add_token(TNot)
    "if" => self.add_token(TIf)
    "then" => self.add_token(TThen)
    "else" => self.add_token(TElse)
    "elif" => self.add_token(TElif)
    "end" => self.add_token(TEnd)
    "as" => self.add_token(TAs)
    "reduce" => self.add_token(TReduce)
    "foreach" => self.add_token(TForeach)
    "try" => self.add_token(TTry)
    "catch" => self.add_token(TCatch)
    "def" => self.add_token(TDef)
    _ => self.add_token(TIdentifier(text))
  }
}

///|
/// Lex a variable ($name)
fn Lexer::lex_variable(self : Lexer) -> Unit {
  self.advance() // skip $
  let start = self.pos
  self.scan_name()
  let name = self.input[start:self.pos].to_owned()
  self.add_token(TVariable(name))
}

///|
/// Lex a format (@name)
fn Lexer::lex_format(self : Lexer) -> Unit {
  self.advance() // skip @
  let start = self.pos
  while self.current().map(is_alnum).unwrap_or(false) {
    self.advance()
  }
  if self.pos == start {
    self.add_token(TAt)
  } else {
    self.add_token(TFormat(self.input[start:self.pos].to_owned()))
  }
}

///|
fn Lexer::scan_name(self : Lexer) -> Unit {
  while true {
    while self.current().map(is_alnum).unwrap_or(false) {
      self.advance()
    }
    if self.current() == Some(':') && self.peek() == Some(':') {
      self.advance()
      self.advance()
    } else {
      break
    }
  }
}
