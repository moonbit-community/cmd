///|
// Strategy: bytere-record-dfa

///|
/// Reusable boolean search for immutable byte records. The bounded lazy DFA
/// handles assertion-free expressions; other cases retain the span engine's
/// acceptance rules. Construct one matcher per consumer, outside its record loop.
struct RecordMatcher {
  pattern : Pattern
  mut dfa : EngineCache[RecordDfa]
  mut span_plan : EngineCache[SpanPlan]
  mut span_dfa : EngineCache[SpanDfa]
  byte_literal : Bytes?
  anchored_linear : Bool
}

///|
pub fn Pattern::record_matcher(self : Pattern) -> RecordMatcher {
  {
    pattern: self,
    dfa: Uninitialized,
    span_plan: Uninitialized,
    span_dfa: Uninitialized,
    byte_literal: self.literal.map(literal => bytes(literal.text)),
    anchored_linear: self.is_anchored_linear(),
  }
}

///|
/// Every matching record contains this literal. An empty result provides no
/// rejection guarantee. This is a filter only, never a substitute for matching.
pub fn RecordMatcher::required_literal(self : RecordMatcher) -> Bytes {
  self.pattern.required_literal
}

///|
fn Pattern::missing_literal(self : Pattern, value : BytesView) -> Bool {
  self.required_literal.length() >= 2 &&
  value.find(self.required_literal) is None
}

///|
fn RecordMatcher::record_dfa(self : RecordMatcher) -> EngineCache[RecordDfa] {
  if self.dfa is Uninitialized {
    self.dfa = engine_cache(RecordDfa::new(self.pattern))
  }
  self.dfa
}

///|
fn RecordMatcher::plan(self : RecordMatcher) -> EngineCache[SpanPlan] {
  if self.span_plan is Uninitialized {
    self.span_plan = engine_cache(SpanPlan::new(self.pattern))
  }
  self.span_plan
}

///|
fn RecordDfa::select(self : RecordDfa, value : BytesView) -> Bool? {
  if self.pattern.required_literal.is_empty() &&
    value.length() >= RECORD_ACCELERATION_MIN_BYTES {
    self.matches_accelerated(value)
  } else {
    self.matches(value)
  }
}

///|
pub fn RecordMatcher::matches(
  self : RecordMatcher,
  value : BytesView,
  whole~ : Bool = false,
  word~ : Bool = false,
) -> Bool {
  if self.pattern.missing_literal(value) {
    return false
  }
  if !whole && !word {
    if self.anchored_linear {
      return self.pattern.matches_anchored_linear(value)
    }
    if self.record_dfa() is Ready(dfa) {
      match dfa.select(value) {
        Some(result) => return result
        None => self.dfa = Disabled
      }
    }
  }
  self.find_span(text(value), whole~, word~) is Some(_)
}

///|
/// Span extraction always retains leftmost-longest selection and capture-aware
/// backreference handling, independently of the boolean acceleration cache.
pub fn RecordMatcher::find_span(
  self : RecordMatcher,
  value : String,
  start~ : Int32 = 0,
  whole~ : Bool = false,
  word~ : Bool = false,
) -> (Int32, Int32)? {
  if self.pattern.literal is None && self.plan() is Ready(plan) {
    return plan.find(self.pattern, value[:], start, whole, word)
  }
  self.pattern.find_span(value, start~, whole~, word~)
}

///|
priv struct RecordDfa {
  pattern : Pattern
  classes : FixedArray[Int32]
  representatives : Array[Int32]
  states : Array[Array[Int32]]
  ids : Map[Array[Int32], Int32]
  edges : FixedArray[Int32]
  skip_plans : FixedArray[EngineCache[RecordSkip]]
  mut skip_budget : Int32
}

///|
fn Instruction::consumes(self : Instruction, byte : Int32) -> Bool {
  match self {
    Byte(expected, _) => byte == expected
    Any(_) => true
    Class(members, _) => members[byte]
    _ => false
  }
}

///|
// Position-dependent assertions and references need context or registers.
fn Pattern::supports_closure(self : Pattern) -> Bool {
  self.program.length() <= RECORD_NFA_STATE_LIMIT &&
  self.references is None &&
  !self.program.iter().any(instruction => instruction is Assert(_, _))
}

///|
fn RecordDfa::new(pattern : Pattern) -> RecordDfa? {
  guard pattern.supports_closure() else { return None }
  let (classes, representatives) = byte_classes(pattern.program)
  let dfa = RecordDfa::{
    pattern,
    classes,
    representatives,
    states: [],
    ids: Map([]),
    edges: FixedArray::make(
      RECORD_DFA_STATE_LIMIT * representatives.length(),
      -1,
    ),
    skip_plans: FixedArray::make(RECORD_DFA_STATE_LIMIT, Uninitialized),
    skip_budget: RECORD_SKIP_PLAN_LIMIT,
  }
  let nodes = pattern.closure([pattern.entry])
  nodes.sort()
  dfa.states.push(nodes)
  dfa.ids[nodes] = 0
  Some(dfa)
}

///|
fn byte_classes(
  program : Array[Instruction],
) -> (FixedArray[Int32], Array[Int32]) {
  let classes = FixedArray::make(256, 0)
  for instruction in program {
    guard instruction is (Byte(_) | Class(_)) else { continue }
    // A byte's old class splits into at most two by this predicate.
    let partitions = FixedArray::make(512, -1)
    let mut count = 0
    for byte in 0..<256 {
      let key = classes[byte] * 2 +
        (if instruction.consumes(byte) { 1 } else { 0 })
      if partitions[key] < 0 {
        partitions[key] = count
        count += 1
      }
      classes[byte] = partitions[key]
    }
  }
  let representatives : Array[Int32] = []
  for byte in 0..<256 {
    if classes[byte] == representatives.length() {
      representatives.push(byte)
    }
  }
  (classes, representatives)
}

///|
fn Pattern::closure(self : Pattern, stack : Array[Int32]) -> Array[Int32] {
  let visited = FixedArray::make(self.program.length(), false)
  let nodes : Array[Int32] = []
  while stack.pop() is Some(pc) {
    if visited[pc] {
      continue
    }
    visited[pc] = true
    match self.program[pc] {
      Split(first, second) => {
        stack.push(first)
        stack.push(second)
      }
      Save(_, next) | SaveOptional(_, next) => stack.push(next)
      _ => nodes.push(pc)
    }
  }
  nodes
}

///|
fn RecordDfa::transition(
  self : RecordDfa,
  row_offset : Int32,
  class : Int32,
) -> Int32 {
  let width = self.representatives.length()
  let row = self.states[row_offset / width]
  let slot = row_offset + class
  if self.edges[slot] != -1 {
    return self.edges[slot]
  }
  let byte = self.representatives[class]
  // In an unanchored boolean search a fresh start is eligible after every byte.
  let seeds = [self.pattern.entry]
  for pc in row {
    let instruction = self.pattern.program[pc]
    if instruction.consumes(byte) {
      match instruction {
        Byte(_, next) | Class(_, next) | Any(next) => seeds.push(next)
        _ => ()
      }
    }
  }
  let nodes = self.pattern.closure(seeds)
  nodes.sort()
  // Accept is instruction zero in every emitted program.
  if nodes[0] == 0 {
    self.edges[slot] = -2
    return -2
  }
  if self.ids.get(nodes) is Some(existing) {
    self.edges[slot] = existing * width
    return existing * width
  }
  if self.states.length() >= RECORD_DFA_STATE_LIMIT {
    return -3
  }
  let next = self.states.length()
  self.ids[nodes] = next
  self.states.push(nodes)
  self.edges[slot] = next * width
  next * width
}

///|
#inline
fn RecordDfa::matches_accelerated(self : RecordDfa, value : BytesView) -> Bool? {
  if self.states[0][0] == 0 {
    return Some(true)
  }
  let mut state = 0
  let mut index = 0
  while index < value.length() {
    if (index & 15) == 0 && value.length() - index >= 32 {
      if self.skip_plan(state) is Some(plan) {
        index = plan.advance(value, index)
        if index == value.length() {
          break
        }
      }
    }
    let byte = value[index]
    let class = self.classes[byte.to_int()]
    let edge = self.edges[state + class]
    let next = if edge == -1 { self.transition(state, class) } else { edge }
    if next == -2 {
      return Some(true)
    }
    if next == -3 {
      return None
    }
    state = next
    index += 1
  }
  Some(false)
}

///|
// A mandatory-literal rejection pass already filters these records. Keep its
// original small scalar DFA loop without per-byte accelerator bookkeeping.
#inline
fn RecordDfa::matches(self : RecordDfa, value : BytesView) -> Bool? {
  if self.states[0][0] == 0 {
    return Some(true)
  }
  let mut state = 0
  for byte in value {
    let class = self.classes[byte.to_int()]
    let edge = self.edges[state + class]
    let next = if edge == -1 { self.transition(state, class) } else { edge }
    if next == -2 {
      return Some(true)
    }
    if next == -3 {
      return None
    }
    state = next
  }
  Some(false)
}

///|
/// A conservative mandatory literal: concatenation requires every child,
/// positive repetition requires its body, and alternatives must agree.
/// Optional/case-folded classes and backreferences contribute no literal.
fn Tree::required_literal(self : Tree) -> String {
  match self {
    Literal(code) => code.unsafe_to_char().to_string()
    Capture(_, inner) => inner.required_literal()
    Repeat(inner, minimum, _) =>
      if minimum > 0 {
        inner.required_literal()
      } else {
        ""
      }
    Sequence(parts) => {
      let mut best = ""
      let mut run = StringBuilder()
      for part in parts {
        if part.is_literal() {
          ignore(part.literal_prefix(run))
        } else {
          let literal = run.to_string()
          if literal.length() > best.length() {
            best = literal
          }
          let required = part.required_literal()
          if required.length() > best.length() {
            best = required
          }
          run = StringBuilder()
        }
      }
      let literal = run.to_string()
      if literal.length() > best.length() {
        literal
      } else {
        best
      }
    }
    Choice(branches) => {
      let required = branches[0].required_literal()
      if branches.iter().all(branch => branch.required_literal() == required) {
        required
      } else {
        ""
      }
    }
    _ => ""
  }
}
