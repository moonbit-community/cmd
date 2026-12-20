///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Parse entry point
pub fn parse(input : String) -> @ast.Expr raise {
  let tokens = lex(input)
  let parser = Parser::new(tokens)
  parser.parse_definitions()
}

///|
/// Parse function definitions followed by expression
fn Parser::parse_definitions(
  self : Parser,
  library~ : Bool = false,
) -> @ast.Expr raise ParseError {
  let defs : Array[@ast.Expr] = []
  while self.current() == Some(TDef) {
    defs.push(self.parse_function_def())
  }
  let body = if library {
    guard self.current() == Some(TEof) else {
      raise InvalidSyntax("A module may contain only imports and definitions")
    }
    @ast.Expr::Identity
  } else {
    self.parse_pipe()
  }
  self.expect(TEof)
  defs.rev_iter().fold(init=body, (expr, def) => @ast.Expr::Pipe(def, expr))
}
