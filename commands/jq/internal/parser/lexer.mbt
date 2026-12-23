///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Main lexing function
pub fn lex(input : String) -> Array[Token] raise LexError {
  tokenize(input).tokens
}

///|
fn tokenize(input : String, origin~ : Int32 = 0) -> Lexer raise LexError {
  let lexer = Lexer::new(input, origin~)
  while true {
    lexer.skip_whitespace()
    lexer.start = lexer.pos
    match lexer.current() {
      None => break
      Some('#') => lexer.skip_comment()
      Some('"') => lexer.lex_string()
      Some('$') => lexer.lex_variable()
      Some('@') => lexer.lex_format()
      Some(c) if is_digit(c) ||
        (
          c == '-' &&
          lexer.peek().map(is_digit).unwrap_or(false) &&
          lexer.starts_operand()
        ) => lexer.lex_number()
      Some(c) if is_alpha(c) => lexer.lex_identifier()
      Some(c) => lexer.lex_symbol(c)
    }
  }
  lexer.add_token(TEof)
  lexer
}

///|
fn Lexer::starts_operand(self : Lexer) -> Bool {
  match self.tokens.last() {
    Some(
      TNumber(_, _)
      | TString(_)
      | TStringInterpolation(_)
      | TTrue
      | TFalse
      | TNull
      | TIdentifier(_)
      | TVariable(_)
      | TFormat(_)
      | TDot
      | TDotDot
      | TRightParen
      | TRightBracket
      | TRightBrace
      | TQuestion
      | TNot,
    ) => false
    _ => true
  }
}
