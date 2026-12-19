///|
pub fn Expression::contains_prune(self : Expression) -> Bool {
  match self {
    Prune => true
    Not(inner) | Observed(inner, _) => inner.contains_prune()
    And(left, right) | Or(left, right) | Comma(left, right) =>
      left.contains_prune() || right.contains_prune()
    _ => false
  }
}

///|
priv enum Operator {
  All
  Any
  Sequence
}

///|
fn Operator::combine(self : Operator, left : Float, right : Float) -> Float {
  match self {
    All => left * right
    Any => Float::min(1.0, left + right)
    Sequence => 1.0
  }
}

///|
fn Operator::join(
  self : Operator,
  left : Expression,
  right : Expression,
) -> Expression {
  match self {
    All => And(left, right)
    Any => Or(left, right)
    Sequence => Comma(left, right)
  }
}

///|
fn Operator::collect(
  self : Operator,
  expr : Expression,
  terms : Array[Expression],
) -> Unit {
  match (self, expr) {
    (All, And(left, right))
    | (Any, Or(left, right))
    | (Sequence, Comma(left, right)) => {
      self.collect(left, terms)
      terms.push(right)
    }
    _ => terms.push(expr)
  }
}

///|
priv struct Plan {
  expr : Expression
  cost : Cost
  original_rate : Float
  rate : Float
}

///|
priv struct Arm {
  plan : Plan
  prefix_rate : Float
}

///|
fn Plan::bucket(self : Plan, level : Optimization) -> Int32? {
  let expr = if self.expr is Observed(inner, _) { inner } else { self.expr }
  match expr {
    Not(_) | And(_, _) | Or(_, _) | Comma(_, _) => None
    Name(_, ..) | Path(_, ..) => Some(0)
    Regex(_, ..) if level is Traditional => Some(1)
    _ =>
      match self.cost {
        NoIo if level >= Basic => Some(0)
        InodeNumber if level >= TypeFirst => Some(1)
        FileType if level >= TypeFirst => Some(2)
        Stat if level is ByCost => Some(3)
        LinkText if level is ByCost => Some(4)
        Access if level is ByCost => Some(5)
        _ => None
      }
  }
}

///|
fn Operator::swap_equal_cost(
  self : Operator,
  left : Plan,
  right : Plan,
) -> Bool {
  match self {
    All => right.rate > left.rate
    Any => right.rate < left.rate
    Sequence => false
  }
}

///|
// Within one cost class findutils holds back the least desirable test. Each
// subsequent test precedes it, including ties. The operator's estimate covers
// this promoted list, which can itself be an operand of a surrounding group.
fn Operator::append_bucket(
  self : Operator,
  bucket : Array[Arm],
  arms : Array[Arm],
  trace : Diagnostics?,
) -> Unit {
  guard bucket.get(0) is Some(first) else { return }
  let start = arms.length()
  if trace is Some(log) && log.opt {
    log.output.write_string("predlist before merge sort:\n")
    let reversed = bucket.copy()
    reversed.rev_in_place()
    self.chain(reversed[:], true).print_tree(log.output, raw=false, depth=2)
  }
  let mut last = first.plan
  let mut rate : Float = 1.0
  for i in 1..<bucket.length() {
    let mut next = bucket[i].plan
    if self.swap_equal_cost(last, next) {
      let previous = last
      last = next
      next = previous
    }
    rate = self.combine(rate, next.rate)
    arms.push({ plan: next, prefix_rate: rate, })
  }
  arms.push({ plan: last, prefix_rate: self.combine(rate, last.rate), })
  if trace is Some(log) && log.opt {
    log.output.write_string("predlist after merge sort:\n")
    self.chain(arms[start:], true).print_tree(log.output, raw=false, depth=2)
  }
  bucket.clear()
}

///|
fn Operator::chain(
  self : Operator,
  arms : ArrayView[Arm],
  observed : Bool,
) -> Expression {
  let mut result = arms[0].plan.expr
  if observed {
    result = result.observed(self.label(result), arms[0].prefix_rate)
  }
  for i in 1..<arms.length() {
    let right = arms[i].plan.expr
    result = self.join(result, right)
    if observed {
      result = result.observed(self.label(right), arms[i].prefix_rate)
    }
  }
  result
}

///|
// Cost promotion stops at actions and at the boundary of a right-hand
// subexpression. At levels 2 and above GNU also compares adjacent arms,
// from right to left. This second pass includes pure comma expressions.
fn Operator::plan_chain(
  self : Operator,
  expr : Expression,
  level : Optimization,
  trace : Diagnostics?,
) -> Plan {
  if trace is Some(log) && log.tree {
    log.output.write_string("Normalized Eval Tree:\n")
    expr.describe(Some(self)).print_tree(log.output, raw=false)
  }
  let terms = []
  self.collect(expr, terms)
  let buckets : Array[Array[Arm]] = [[], [], [], [], [], []]
  let fixed : Array[Arm] = []
  let arms : Array[Arm] = []
  let promotions = if trace is Some(log) && log.opt { Some([]) } else { None }
  fn flush() {
    if promotions is Some(lines) && trace is Some(log) {
      for line in lines.rev_iter() {
        log.output.write_string(line)
      }
      lines.clear()
    }
    buckets.each(bucket => self.append_bucket(bucket, arms, trace))
    arms.append(fixed)
    fixed.clear()
  }
  let mut original : Float = 1.0
  let mut cost : Cost = NoIo
  for i, term in terms {
    let plan = term.plan(level, trace)
    if trace is Some(_) &&
      plan.cost is SideEffect &&
      plan.expr is Observed(And(_, _) | Or(_, _) | Comma(_, _), info) {
      info.effects = true
    }
    original = if i == 0 && !(self is Sequence) {
      plan.original_rate
    } else {
      self.combine(original, plan.original_rate)
    }
    cost = if cost < plan.cost { plan.cost } else { cost }
    let arm = { plan, prefix_rate: original, }
    if plan.cost is SideEffect {
      flush()
      arms.push(arm)
    } else if !(self is Sequence) && plan.bucket(level) is Some(index) {
      if promotions is Some(lines) &&
        trace is Some(log) &&
        !(plan.cost is NoIo && index != 0) {
        lines.push(plan.promotion(log.level))
      }
      buckets[index].push(arm)
    } else {
      fixed.push(arm)
    }
  }
  flush()
  let rate = arms[arms.length() - 1].prefix_rate
  if level >= TypeFirst {
    for i = arms.length() - 1; i > 0; i = i - 1 {
      let left = arms[i - 1].plan
      let right = arms[i].plan
      let swap = !(left.cost is SideEffect || right.cost is SideEffect) &&
        (
          left.cost > right.cost ||
          (left.cost == right.cost && self.swap_equal_cost(left, right))
        )
      if trace is Some(log) && log.opt {
        self.show_swap(log.output, arms[:i + 1], swap)
      }
      if swap {
        // Swaps move the operands. The operators retain their estimates.
        arms[i - 1] = { ..arms[i - 1], plan: right, }
        arms[i] = { ..arms[i], plan: left, }
        if trace is Some(log) && log.opt {
          self.show_swap(log.output, arms[:i + 1], false)
        }
      }
    }
    if trace is Some(log) && log.opt {
      log.output.write_string(
        "Not an arm swap candidate (Doesn't have two arms):\n",
      )
      self.chain(arms[:1], true).print_tree(log.output, raw=false)
      for arm in arms {
        if arm.plan.expr is Observed(And(_, _) | Or(_, _) | Comma(_, _), _) {
          continue
        }
        log.output.write_string(
          "Not an arm swap candidate (Not a binary operation):\n",
        )
        arm.plan.expr.print_tree(log.output, raw=false)
      }
    }
  }
  let result = self.chain(arms[:], trace is Some(_))
  { expr: result, cost, original_rate: original, rate, }
}

///|
fn Expression::plan(
  self : Expression,
  level : Optimization,
  trace : Diagnostics?,
) -> Plan {
  let (cost, rate) : (Cost, Float) = match self {
    Observed(inner, _) => return { ..inner.plan(level, None), expr: self, }
    And(_, _) => return All.plan_chain(self, level, trace)
    Or(_, _) => return Any.plan_chain(self, level, trace)
    Comma(_, _) => return Sequence.plan_chain(self, level, trace)
    Not(inner) => {
      let child = inner.plan_root(level, trace)
      let rate : Float = 1.0 - child.original_rate
      let expr = Not(child.expr)
      return {
        expr: if trace is Some(_) {
          expr.observed(
            inner.negation(),
            rate,
            effects=child.cost is SideEffect,
          )
        } else {
          expr
        },
        cost: child.cost,
        original_rate: rate,
        rate,
      }
    }
    Name(_, rate~) | Path(_, rate~) | Regex(_, rate~) => (NoIo, rate)
    Always(value) => (NoIo, if value { 1.0 } else { 0.0 })
    Kind(types) => (FileType, file_type_rate(types))
    Inode(_, _) => (InodeNumber, 1.0e-6)
    LinkName(_, rate~) => (LinkText, rate)
    Filesystem(_, rate~) => (Stat, rate)
    XKind(types) => (Stat, file_type_rate(types))
    Empty | SameFile(_) => (Stat, 0.01)
    Size(comparison, value, unit) =>
      (
        Stat,
        match comparison {
          Exact => 0.01
          Greater => if value * unit > 20480UL { 0.1 } else { 0.9 }
          Less => if value * unit > 20480UL { 0.9 } else { 0.1 }
        },
      )
    TimeAge(_, _, rate~) | Newer(_, _, rate~) => (Stat, rate)
    Used(query) => (Stat, age_rate(query.reference.seconds / 86400L))
    Readable | Writable => (Access, 0.9)
    Executable => (Access, 0.2)
    Action(_) | Prune => (SideEffect, 1.0)
  }
  { expr: self, cost, original_rate: rate, rate, }
}

///|
fn Expression::plan_root(
  self : Expression,
  level : Optimization,
  trace : Diagnostics?,
) -> Plan {
  if trace is Some(_) && !(self is (And(_, _) | Or(_, _) | Comma(_, _))) {
    All.plan_chain(self, level, trace)
  } else {
    self.plan(level, trace)
  }
}

///|
pub fn Expression::optimize(
  self : Expression,
  level : Optimization,
  implicit_print~ : Bool = false,
  trace~ : Diagnostics? = None,
) -> Expression {
  let expr = if implicit_print {
    let print = Action(Write(Stdout, Path(zero=false)))
    match trace {
      None => And(self, print)
      Some(log) => {
        let print = print.observe_primary("-print", None)
        if log.empty {
          print
        } else {
          And(self, print)
        }
      }
    }
  } else {
    self
  }
  if trace is Some(log) && log.tree {
    log.output.write_string("Eval Tree:\n")
    expr.describe(None).print_tree(log.output, raw=true)
  }
  let result = expr.plan_root(level, trace).expr
  if trace is Some(log) && log.tree {
    log.output.write_string("Optimized Eval Tree:\n")
    result.print_tree(log.output, raw=false)
    log.output.write_string("Optimized command line:\n")
    result.print_line(log.output, rates=log.rates)
    log.output.write_char('\n')
  }
  result
}
