///|
priv enum TermKind {
  Primary(Expression)
  Open
  Close
  Negate
  Conjunction
  Disjunction
  ListOperator
}

///|
priv struct Term {
  kind : TermKind
  mut spelling : String
}

///|
priv struct Terms {
  terms : Array[Term]
  mut pos : Int32
  implicit_print : Bool
}

///|
fn Terms::primary(self : Terms) -> Expression raise ParseError {
  let before = self.terms.get(self.pos - 1)
  guard self.terms.get(self.pos) is Some(term) else {
    if self.implicit_print && before is Some(previous) {
      raise ParseError("expected an expression after '\{previous.spelling}'")
    }
    raise ParseError("invalid expression")
  }
  self.pos += 1
  match term.kind {
    Primary(value) => value
    Negate => Not(self.primary())
    Open => {
      guard self.terms.get(self.pos) is Some(next) else {
        raise ParseError(
          "invalid expression; expected to find a ')' but didn't see one. Perhaps you need an extra predicate after '\{term.spelling}'",
        )
      }
      if next.kind is Close {
        raise ParseError(
          "invalid expression; empty parentheses are not allowed.",
        )
      }
      let inner = self.expression(1)
      guard self.terms.get(self.pos) is Some({ kind: Close, .. }) else {
        raise ParseError(
          "invalid expression; I was expecting to find a ')' somewhere but did not see one.",
        )
      }
      self.pos += 1
      inner
    }
    Close => {
      if before is Some(previous) {
        raise ParseError(
          "expected an expression between '\{previous.spelling}' and ')'",
        )
      }
      raise ParseError(
        "invalid expression: expected expression before closing parentheses '\{term.spelling}'.",
      )
    }
    Conjunction | Disjunction | ListOperator =>
      raise ParseError(
        "invalid expression; you have used a binary operator '\{term.spelling}' with nothing before it.",
      )
  }
}

///|
// Adjacent primaries imply AND. Parsing the right operand at the next higher
// precedence makes repeated binary operators associate from left to right.
fn Terms::expression(
  self : Terms,
  minimum : Int32,
) -> Expression raise ParseError {
  let mut left = self.primary()
  while self.terms.get(self.pos) is Some(next) {
    let precedence = match next.kind {
      Close => break
      ListOperator => 1
      Disjunction => 2
      _ => 3
    }
    if precedence < minimum {
      break
    }
    if next.kind is (ListOperator | Disjunction | Conjunction) {
      self.pos += 1
    }
    let right = self.expression(precedence + 1)
    left = match next.kind {
      ListOperator => Comma(left, right)
      Disjunction => Or(left, right)
      _ => And(left, right)
    }
  }
  left
}
