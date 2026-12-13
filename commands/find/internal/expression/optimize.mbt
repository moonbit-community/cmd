///|
pub fn Expression::contains_prune(self : Expression) -> Bool {
  match self {
    Prune => true
    Not(inner) => inner.contains_prune()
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
  match self.expr {
    Not(_) | And(_, _) | Or(_, _) | Comma(_, _) => None
    Name(_, ..) | Path(_, ..) => Some(0)
    Regex(_, ..) if level is Traditional => Some(1)
    _ =>
      match self.cost {
        NoIo if level >= Basic => Some(0)
        InodeNumber if level >= TypeFirst => Some(1)
        FileType if level >= TypeFirst => Some(2)
        Stat if level is ByCost => Some(3)
        Access if level is ByCost => Some(4)
        _ => None
      }
  }
}

///|
// Within one cost class findutils holds back the least desirable test. Each
// subsequent test precedes it, including ties. The operator's estimate covers
// this promoted list, which can itself be an operand of a surrounding group.
fn Operator::append_bucket(
  self : Operator,
  bucket : Array[Plan],
  arms : Array[Arm],
) -> Unit {
  guard bucket.get(0) is Some(first) else { return }
  let mut last = first
  let mut rate : Float = 1.0
  for i in 1..<bucket.length() {
    let mut next = bucket[i]
    if (self is All && next.rate > last.rate) ||
      (self is Any && next.rate < last.rate) {
      let previous = last
      last = next
      next = previous
    }
    rate = self.combine(rate, next.rate)
    arms.push({ plan: next, prefix_rate: rate, })
  }
  arms.push({ plan: last, prefix_rate: self.combine(rate, last.rate), })
  bucket.clear()
}

///|
// Cost promotion stops at actions and at the boundary of a right-hand
// subexpression. At levels 2 and above GNU also compares adjacent arms,
// from right to left. This second pass includes pure comma expressions.
fn Operator::plan_chain(
  self : Operator,
  expr : Expression,
  level : Optimization,
) -> Plan {
  let terms = []
  self.collect(expr, terms)
  let buckets : Array[Array[Plan]] = [[], [], [], [], []]
  let fixed : Array[Arm] = []
  let arms : Array[Arm] = []
  fn flush() {
    buckets.each(bucket => self.append_bucket(bucket, arms))
    arms.append(fixed)
    fixed.clear()
  }
  let mut original : Float = 1.0
  let mut cost : Cost = NoIo
  for i, term in terms {
    let plan = term.plan(level)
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
      buckets[index].push(plan)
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
      if left.cost is SideEffect || right.cost is SideEffect {
        continue
      }
      if left.cost > right.cost ||
        (
          left.cost == right.cost &&
          (
            (self is All && right.rate > left.rate) ||
            (self is Any && right.rate < left.rate)
          )
        ) {
        arms.swap(i - 1, i)
      }
    }
  }
  let mut result = arms[0].plan.expr
  for i in 1..<arms.length() {
    result = self.join(result, arms[i].plan.expr)
  }
  { expr: result, cost, original_rate: original, rate, }
}

///|
fn Expression::plan(self : Expression, level : Optimization) -> Plan {
  let (cost, rate) : (Cost, Float) = match self {
    And(_, _) => return All.plan_chain(self, level)
    Or(_, _) => return Any.plan_chain(self, level)
    Comma(_, _) => return Sequence.plan_chain(self, level)
    Not(inner) => {
      let child = inner.plan(level)
      let rate : Float = 1.0 - child.original_rate
      return {
        expr: Not(child.expr),
        cost: child.cost,
        original_rate: rate,
        rate,
      }
    }
    Name(_, rate~) | Path(_, rate~) | Regex(_, rate~) => (NoIo, rate)
    Always(value) => (NoIo, if value { 1.0 } else { 0.0 })
    Kind(types) => (FileType, file_type_rate(types))
    Inode(_, _) => (InodeNumber, 1.0e-6)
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
pub fn Expression::optimize(
  self : Expression,
  level : Optimization,
) -> Expression {
  self.plan(level).expr
}
