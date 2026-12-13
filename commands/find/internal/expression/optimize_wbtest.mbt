///|
// Orders recorded from GNU findutils 4.10.0 with -D opt.
test "type and cost optimization order stat and access tests differently" {
  let size : Expression = Size(Greater, 1UL, 1UL)
  let expr : Expression = And(
    And(And(And(Readable, Empty), Executable), size),
    Writable,
  )
  assert_true(
    expr.optimize(Basic)
    is And(And(And(And(Readable, Empty), Executable), Size(_, _, _)), Writable),
  )
  assert_true(
    expr.optimize(TypeFirst)
    is And(And(And(And(Size(_, _, _), Readable), Empty), Executable), Writable),
  )
  assert_true(
    expr.optimize(ByCost)
    is And(And(And(And(Size(_, _, _), Empty), Writable), Executable), Readable),
  )
}

///|
test "a nested disjunction carries its estimated success into the outer conjunction" {
  let recent : Expression = TimeAge(
    ModificationTime,
    {
      comparison: Exact,
      reference: { seconds: 0L, nanoseconds: 0, },
      window: 86400L,
    },
    rate=0.39,
  )
  let expr : Expression = And(
    And(And(Readable, Or(Empty, recent)), Size(Greater, 1UL, 1UL)),
    Executable,
  )
  assert_true(
    expr.optimize(TypeFirst)
    is And(
      And(And(Size(_, _, _), Readable), Or(Empty, TimeAge(_, _, ..))),
      Executable,
    ),
  )
  assert_true(
    expr.optimize(ByCost)
    is And(
      And(And(Or(Empty, TimeAge(_, _, ..)), Size(_, _, _)), Executable),
      Readable,
    ),
  )
}
