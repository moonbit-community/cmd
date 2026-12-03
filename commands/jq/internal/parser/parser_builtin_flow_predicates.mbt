///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Parse flow predicate built-ins
fn Parser::parse_builtin_flow_predicates(
  self : Parser,
  name : String,
) -> @ast.Expr? raise ParseError {
  match name {
    "any" | "all" => {
      let args = self.parse_arguments()
      let (source, condition) = match args {
        [] => return Some(if name == "all" { All } else { Any })
        [condition] => (@ast.Expr::Index([]), condition)
        [source, condition] => (source, condition)
        _ => return None
      }
      Some(
        if name == "all" {
          AllGen(source, condition)
        } else {
          AnyGen(source, condition)
        },
      )
    }
    "isempty" =>
      match self.parse_arguments() {
        [source] => Some(AllGen(source, Literal(Bool(false))))
        _ => None
      }
    _ => None
  }
}
