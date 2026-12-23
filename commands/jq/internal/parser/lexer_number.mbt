///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Lex a number
fn Lexer::lex_number(self : Lexer) -> Unit raise LexError {
  let start = self.pos
  if start >= self.input.length() {
    raise InvalidNumber(start, "")
  }
  if self.current() == Some('-') {
    self.advance()
  }
  let mut has_dot = false
  while true {
    match self.current() {
      Some(c) if is_digit(c) => {
        self.advance()
        continue
      }
      Some('.') if !has_dot && self.peek().map(is_digit).unwrap_or(false) => {
        self.advance()
        has_dot = true
        continue
      }
      _ => break
    }
  }
  if self.current() is (Some('e') | Some('E')) {
    self.advance()
    if self.current() is (Some('+') | Some('-')) {
      self.advance()
    }
    guard self.current() is Some(c) && is_digit(c) else {
      raise InvalidNumber(start, self.input[start:self.pos].to_owned())
    }
    while self.current() is Some(c) && is_digit(c) {
      self.advance()
    }
  }
  let text = self.input[start:self.pos].to_owned()
  guard @ast.parse_number(text) is Some(Number(n, repr=Some(literal))) else {
    raise InvalidNumber(start, text)
  }
  self.add_token(TNumber(n, literal))
}
