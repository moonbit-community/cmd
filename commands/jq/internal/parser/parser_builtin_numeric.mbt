///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Parse numeric built-ins
fn Parser::parse_builtin_numeric(
  self : Parser,
  name : String,
) -> @ast.Expr? raise ParseError {
  match name {
    "add" =>
      match self.parse_arguments() {
        [] => Some(Add)
        [source] => {
          // The binding cannot occur in a user program.
          let item = ":add"
          Some(
            Reduce(
              source,
              item,
              Literal(Null),
              Operation(Identity, Add, Variable(item)),
            ),
          )
        }
        _ => None
      }
    "nan" => Some(Constant(Json::number(@double.not_a_number)))
    "infinite" => Some(Constant(Json::number(@double.infinity)))
    "trunc" => Some(UnaryMath(Trunc))
    "fabs" => Some(UnaryMath(Absolute))
    "exp2" => Some(UnaryMath(Exp2))
    "exp10" => Some(UnaryMath(Exp10))
    "expm1" => Some(UnaryMath(Expm1))
    "log1p" => Some(UnaryMath(Log1p))
    "log2" => Some(UnaryMath(Log2))
    "log10" => Some(UnaryMath(Log10))
    "sinh" => Some(UnaryMath(Sinh))
    "cosh" => Some(UnaryMath(Cosh))
    "tanh" => Some(UnaryMath(Tanh))
    "asinh" => Some(UnaryMath(Asinh))
    "acosh" => Some(UnaryMath(Acosh))
    "atanh" => Some(UnaryMath(Atanh))
    "rint" | "nearbyint" => Some(UnaryMath(NearestEven))
    "modf" => Some(UnaryMath(Modf))
    "frexp" => Some(UnaryMath(Frexp))
    "logb" => Some(UnaryMath(Logb))
    "significand" => Some(UnaryMath(Significand))
    "cbrt" => Some(UnaryMath(Cbrt))
    "floor" => Some(Floor)
    "sqrt" => Some(Sqrt)
    "min" => Some(Min)
    "min_by" => {
      self.expect(TLeftParen)
      let expr = self.parse_pipe()
      self.expect(TRightParen)
      Some(MinBy(expr))
    }
    "max" => Some(Max)
    "max_by" => {
      self.expect(TLeftParen)
      let expr = self.parse_pipe()
      self.expect(TRightParen)
      Some(MaxBy(expr))
    }
    "round" => Some(Round)
    "ceil" => Some(Ceil)
    "abs" => Some(Abs)
    "pow" => {
      self.expect(TLeftParen)
      let base = self.parse_pipe()
      if self.consume(TSemicolon) {
        let exponent = self.parse_pipe()
        self.expect(TRightParen)
        Some(BinaryMath(Power, base, exponent))
      } else {
        self.expect(TRightParen)
        Some(Pow(base))
      }
    }
    "log" => Some(Log)
    "exp" => Some(Exp)
    "sin" => Some(Sin)
    "cos" => Some(Cos)
    "tan" => Some(Tan)
    "asin" => Some(Asin)
    "acos" => Some(Acos)
    "atan" => Some(Atan)
    _ => {
      let op : @ast.BinaryMath = match name {
        "atan2" => Atan2
        "hypot" => Hypot
        "fmin" => Minimum
        "fmax" => Maximum
        "fmod" => Fmod
        "fdim" => PositiveDifference
        "copysign" => CopySign
        "ldexp" | "scalbln" => Scale
        _ => return None
      }
      let saved = self.pos
      match self.parse_arguments() {
        [left, right] => Some(BinaryMath(op, left, right))
        _ => {
          self.pos = saved
          None
        }
      }
    }
  }
}
