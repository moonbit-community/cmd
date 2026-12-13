///|
// Only -D tree, opt or rates retains argument spelling and per-node counters.
pub struct Diagnostics {
  priv mut level : String
  mut tree : Bool
  mut rates : Bool
  priv mut opt : Bool
  priv mut empty : Bool
  output : StringBuilder
}

///|
pub fn Diagnostics::new() -> Diagnostics {
  {
    level: "1",
    tree: false,
    rates: false,
    opt: false,
    empty: false,
    output: StringBuilder(),
  }
}

///|
// Levels above three use the same plan but GNU prints the exact number.
pub fn Diagnostics::set_level(self : Diagnostics, level : StringView) -> Unit {
  let digits = level.trim_start(chars="0")
  self.level = if digits.is_empty() { "0" } else { digits.to_owned() }
}

///|
pub fn Diagnostics::enable(self : Diagnostics, flag : StringView) -> Unit {
  self.tree = self.tree || flag != "rates"
  self.rates = self.rates || flag is ("rates" | "all")
  self.opt = self.opt || flag is ("opt" | "all")
}

///|
fn Diagnostics::list(
  self : Diagnostics,
  terms : Array[Term],
  implicit : Bool,
) -> Unit {
  self.empty = terms.is_empty()
  for i, term in terms {
    if i > 0 &&
      term.kind is Primary(Observed(_, info)) &&
      terms[i - 1].spelling is ("-and" | "-or" | "-not") {
      info.prefix = terms[i - 1].spelling
    }
  }
  guard self.tree else { return }
  let out = self.output
  out.write_string("Predicate List:\n")
  if implicit && !self.empty {
    out.write_string("[(] ")
  }
  let mut operand = false
  for term in terms {
    if operand && term.kind is (Primary(_) | Open | Negate) {
      out.write_string("[-a] ")
    }
    out.write_string("[\{term.spelling}] ")
    operand = term.kind is (Primary(_) | Close)
  }
  if implicit {
    if !self.empty {
      out.write_string("[)] [-a] ")
    }
    out.write_string("[-print] ")
  }
  out.write_char('\n')
}

///|
pub struct Predicate {
  priv label : String
  priv mut prefix : String
  priv rate : Float
  priv mut effects : Bool
  priv mut successes : Int64
  priv mut visits : Int64
}

///|
pub fn Predicate::record(self : Predicate, matched : Bool) -> Unit {
  self.visits += 1
  if matched {
    self.successes += 1
  }
}

///|
fn Expression::observed(
  self : Expression,
  label : String,
  rate : Float,
  effects~ : Bool = false,
) -> Expression {
  Observed(self, {
    label,
    rate,
    effects,
    prefix: "",
    successes: 0L,
    visits: 0L,
  })
}

///|
fn Expression::observe_primary(
  self : Expression,
  name : String,
  arg : String?,
) -> Expression {
  let label = match arg {
    None => name
    Some(text) if name == "-size" &&
      text.rev_iter().next() is Some('b' | 'c' | 'w' | 'k' | 'K' | 'M' | 'G') =>
      name + " " + text[:text.length() - 1].to_owned()
    Some(text) if name == "-printf" => name + " " + format_label(text)
    Some(text) => name + " " + text
  }
  let plan = self.plan(Basic, None)
  self.observed(label, plan.rate, effects=plan.cost is SideEffect)
}

///|
fn Expression::predicate(self : Expression) -> Predicate {
  guard self is Observed(_, info) else { abort("unobserved predicate") }
  info
}

///|
fn Operator::label(self : Operator, right : Expression) -> String {
  let prefix = right.predicate().prefix
  match self {
    All => if prefix == "-and" { prefix } else { "-a" }
    Any => if prefix == "-or" { prefix } else { "-o" }
    Sequence => ","
  }
}

///|
fn Expression::negation(self : Expression) -> String {
  if self is Observed(_, { prefix: "-not", .. }) {
    "-not"
  } else {
    "!"
  }
}

///|
// GNU normalizes the leftmost operand of each chain by adding a binary
// operator with no left child. Its right child is the entire operand.
fn Expression::describe(self : Expression, head : Operator?) -> Expression {
  let op : Operator = match self {
    And(_, _) => All
    Or(_, _) => Any
    Comma(_, _) => Sequence
    _ => {
      let single = if self is Not(child) {
        let right = child.describe(None)
        Not(right).observed(child.negation(), 1.0 - right.predicate().rate)
      } else {
        self
      }
      return match head {
        None => single
        Some(op) =>
          single.observed(
            op.label(single),
            if op is Sequence {
              1.0
            } else {
              single.predicate().rate
            },
          )
      }
    }
  }
  guard self is (And(left, right) | Or(left, right) | Comma(left, right)) else {
    abort("expected a binary predicate")
  }
  let l = left.describe(if head is Some(_) { Some(op) } else { None })
  let r = right.describe(None)
  let rate = op.combine(l.predicate().rate, r.predicate().rate)
  op.join(l, r).observed(op.label(r), rate)
}

///|
fn rate_text(value : Double, alternate~ : Bool = false) -> String {
  let number = @numfmt.parse_prefix(value.to_string(), Binary64).0
  @numfmt.format_magnitude(number, 'g', Some(4), alternate, Binary64)
}

///|
fn Expression::children(self : Expression) -> (Expression?, Expression?) {
  match self {
    And(l, r) | Or(l, r) | Comma(l, r) => (Some(l), Some(r))
    Not(r) => (None, Some(r))
    Observed(_, _) => (None, Some(self))
    _ => (None, None)
  }
}

///|
fn Expression::cost_name(self : Expression, needs : Requirements) -> String {
  match self {
    Action(Exec(_, Batch(_), ..)) => "EventualExec"
    Action(Exec(_, _, ..)) => "ImmediateExec"
    Readable | Writable | Executable => "AccessInfo"
    LinkName(_, ..) => "LinkName"
    Action(Write(_, Formatted(parts))) if parts.any(p => {
        p is Field(LinkTarget, ..)
      }) => "LinkName"
    Action(Write(_, Formatted(parts))) if parts.any(p => {
        p is Field(SecurityContext, ..)
      }) => "AccessInfo"
    _ if needs.stat => "StatInfo"
    _ if needs.kind => "Type"
    _ if needs.inode => "InodeNumber"
    _ => "Nothing"
  }
}

///|
fn Expression::print_tree(
  self : Expression,
  out : StringBuilder,
  raw~ : Bool,
  depth~ : Int32 = 0,
) -> Unit {
  guard self is Observed(inner, info) else { abort("unobserved predicate") }
  let indent = "    ".repeat(depth)
  let description = match inner {
    Not(_) => "uni_op prec=negate"
    And(_, _) | Or(_, _) | Comma(_, _) | Observed(_, _) =>
      match info.label {
        "," => "bi_op prec=comma"
        "-o" | "-or" => "bi_op prec=or"
        _ => "bi_op prec=and"
      }
    _ => "primary prec=no"
  }
  let needs = inner.requirements()
  let cost = if raw && !(inner is Action(Write(_, Formatted(_)))) {
    "Unknown"
  } else {
    inner.cost_name(needs)
  }
  let rate = rate_text(info.rate.to_double(), alternate=true)
  let effects = if info.effects { "side effects " } else { "no side effects " }
  out.write_string(
    "\{indent}pred=[\{info.label}] type=\{description} cost=\{cost} est_success_rate=\{rate} \{effects}",
  )
  let fields = []
  if needs.stat {
    fields.push("stat")
  }
  if needs.inode {
    fields.push("inode")
  }
  if needs.kind {
    fields.push("type")
  }
  if !fields.is_empty() {
    out.write_string("Needs " + fields.join(","))
  }
  out.write_char('\n')
  let (left, right) = inner.children()
  guard right is Some(child) else {
    out.write_string(indent + "no children.\n")
    return
  }
  match left {
    None => out.write_string(indent + "no left.\n")
    Some(node) => {
      out.write_string(indent + "left:\n")
      node.print_tree(out, raw~, depth=depth + 1)
    }
  }
  out.write_string(indent + "right:\n")
  child.print_tree(out, raw~, depth=depth + 1)
}

///|
fn Expression::print_line(
  self : Expression,
  out : StringBuilder,
  rates~ : Bool,
  nested~ : Bool = false,
) -> Unit {
  guard self is Observed(inner, info) else { abort("unobserved predicate") }
  if nested && inner is Observed(_, _) && info.label != "," {
    inner.print_line(out, rates~, nested=true)
    return
  }
  let (left, right) = inner.children()
  let parens = nested && right is Some(_)
  if parens {
    out.write_string(" ( ")
  }
  if left is Some(child) {
    child.print_line(out, rates~, nested=true)
  }
  let needs = inner.requirements()
  if needs.stat {
    out.write_string("[call stat] ")
  }
  if needs.kind {
    out.write_string("[need type] ")
  }
  if needs.inode {
    out.write_string("[need inum] ")
  }
  out.write_string(
    "\{info.label} [est success rate \{rate_text(info.rate.to_double())}] ",
  )
  if rates {
    let real = if info.visits == 0L {
      "_"
    } else {
      rate_text(info.successes.to_double() / info.visits.to_double())
    }
    out.write_string(
      "[real success rate \{info.successes}/\{info.visits}=\{real}] ",
    )
  }
  if right is Some(child) {
    child.print_line(out, rates~, nested=true)
  }
  if parens {
    out.write_string(" ) ")
  }
}

///|
fn Plan::promotion(self : Plan, number : String) -> String {
  guard self.expr is Observed(inner, info) else {
    abort("unobserved predicate")
  }
  if self.cost is NoIo {
    "-O\{number}: promoting cheap predicate \{info.label} into name_list\n"
  } else {
    let cost = inner.cost_name(inner.requirements())
    "-O\{number}: categorising predicate \{info.label} by cost (\{cost})\n"
  }
}

///|
fn fixed_rate(rate : Float) -> String {
  let value = @numfmt.parse_prefix(rate.to_double().to_string(), Binary64).0
  @numfmt.format_magnitude(value, 'f', Some(6), false, Binary64)
}

///|
fn Operator::show_swap(
  self : Operator,
  out : StringBuilder,
  arms : ArrayView[Arm],
  swap : Bool,
) -> Unit {
  let left = arms[arms.length() - 2].plan
  let right = arms[arms.length() - 1].plan
  if left.cost == right.cost && !(left.cost is SideEffect) {
    out.write_string(
      "Success rates: l=\{fixed_rate(left.rate)}, r=\{fixed_rate(right.rate)}\n",
    )
  }
  if swap {
    out.write_string("Performing arm swap on:\n")
  } else {
    let reason = if left.cost is SideEffect {
      "Left subtree has side-effects"
    } else if right.cost is SideEffect {
      "Right subtree has side-effects"
    } else if left.cost < right.cost {
      "efficient as-is"
    } else {
      match self {
        All => "Operation is AND; right success rate <= left"
        Any => "Operation is OR; right success rate >= left"
        Sequence => "Not 'AND' or 'OR'"
      }
    }
    out.write_string("Not an arm swap candidate (\{reason}):\n")
  }
  self.chain(arms, true).print_tree(out, raw=false)
}

///|
pub fn Expression::success_rates(self : Expression) -> String {
  let out = StringBuilder()
  out.write_string("Predicate success rates after completion:\n")
  self.print_line(out, rates=true)
  out.write_char('\n')
  out.to_string()
}
