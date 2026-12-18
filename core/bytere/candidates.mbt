///|
type CandidateCache = Map[(Int32, Int32), Array[(Int32, Int32)]]

///|
/// Stored relative to the attempted start. Assertions and captures always
/// address the original record.
priv struct NodeLog {
  start : Int32
  rows : Array[Set[Int32]]
}

///|
fn NodeLog::new(start : Int32, end : Int32) -> NodeLog {
  { start, rows: Array::makei(end - start + 1, _ => Set([])), }
}

///|
#alias("_[_]")
fn NodeLog::at(self : NodeLog, position : Int32) -> Set[Int32] {
  self.rows[position - self.start]
}

///|
#alias("_[_]=_")
fn NodeLog::set(self : NodeLog, position : Int32, nodes : Set[Int32]) -> Unit {
  self.rows[position - self.start] = nodes
}

///|
fn Instruction::closes(self : Instruction, group : Int32) -> Bool {
  match self {
    Save(slot, _) => slot == group * 2 + 1
    SaveOptional(capture, _) => capture == group
    _ => false
  }
}

///|
fn ReferenceProgram::epsilon_nodes(
  self : ReferenceProgram,
  value : CaptureInput,
  position : Int32,
  node : Int32,
  nodes : Set[Int32],
) -> Unit {
  let pending = [node]
  while pending.pop() is Some(pc) {
    if nodes.contains(pc) || !self.previous_allows(value, pc, position) {
      continue
    }
    nodes.insert(pc)
    match self.program[pc] {
      Split(first, second) => {
        pending.push(second)
        pending.push(first)
      }
      Save(_, next) | SaveOptional(_, next) => pending.push(next)
      Assert(assertion, next) =>
        if assertion is (End | LineEnd) || value.assertion(assertion, position) {
          pending.push(next)
        }
      _ => ()
    }
  }
}

///|
fn ReferenceProgram::byte_next(
  self : ReferenceProgram,
  value : CaptureInput,
  pc : Int32,
  position : Int32,
) -> Int32? {
  if position >= value.length() || !self.allows(value, pc, position) {
    return None
  }
  value.consume(self.program[pc], position)
}

///|
fn ReferenceProgram::arrival(
  self : ReferenceProgram,
  value : CaptureInput,
  from : (Int32, Int32),
  to : (Int32, Int32),
  group : Int32,
  stop_close : Bool,
  cache : CandidateCache,
) -> Bool {
  let stack = [from]
  let seen : Set[(Int32, Int32)] = Set([])
  while stack.pop() is Some((pc, position)) {
    if position > to.1 ||
      !seen.insert_and_check((pc, position)) ||
      !self.previous_allows(value, pc, position) {
      continue
    }
    if (pc, position) == to {
      return true
    }
    match self.program[pc] {
      Split(first, second) => {
        stack.push((second, position))
        stack.push((first, position))
      }
      Save(slot, next) => {
        if slot / 2 == group && (slot % 2 == 1) == stop_close {
          continue
        }
        stack.push((next, position))
      }
      SaveOptional(capture, next) =>
        if capture != group || !stop_close {
          stack.push((next, position))
        }
      Assert(assertion, next) =>
        if assertion is (End | LineEnd) || value.assertion(assertion, position) {
          stack.push((next, position))
        }
      Reference(_, next) =>
        if cache.get((pc, position)) is Some(spans) {
          for (left, right) in spans {
            stack.push(
              (
                if left == right {
                  self.empty_next[pc]
                } else {
                  next
                },
                position + right - left,
              ),
            )
          }
        }
      _ =>
        if self.byte_next(value, pc, position) is Some(next) {
          stack.push((next, position + 1))
        }
    }
  }
  false
}

///|
// Keep the ordered node set at each byte separately from capture registers.
// GNU selects the first closing node at a byte, then checks arrival without
// crossing another close/open of that group. Cache spans, not report tags.
fn ReferenceProgram::candidate_log(
  self : ReferenceProgram,
  value : CaptureInput,
  start : Int32,
  whole : Bool,
  word : Bool,
) -> (CandidateCache, Int32?, NodeLog) {
  let log = NodeLog::{ start, rows: [], }
  // References can jump over positions. Keep the gap until the last scheduled
  // destination, but never allocate the unmatched tail of the record.
  let pending = [[self.entry]]
  fn schedule(position : Int32, pc : Int32) {
    let index = position - start
    while pending.length() <= index {
      pending.push([])
    }
    pending[index].push(pc)
  }
  let cache : CandidateCache = Map([])
  let tops : Array[(Int32, Int32)] = []
  let registered : Set[(Int32, Int32)] = Set([])
  let mut end : Int32? = None
  for index = 0; index < pending.length(); index = index + 1 {
    let position = start + index
    let nodes : Set[Int32] = Set([])
    log.rows.push(nodes)
    for pc in pending[index] {
      self.epsilon_nodes(value, position, pc, nodes)
    }
    if position == start {
      let mut changed = true
      while changed {
        changed = false
        for pc in nodes.iter().to_array() {
          if self.program[pc] is Reference(group, _) &&
            !nodes.contains(self.empty_next[pc]) {
            if nodes.iter().any(pc => self.program[pc].closes(group)) {
              let before = nodes.length()
              self.epsilon_nodes(value, position, self.empty_next[pc], nodes)
              changed = changed || before != nodes.length()
            }
          }
        }
      }
    }
    let mut previous_size = -1
    while previous_size != nodes.length() {
      previous_size = nodes.length()
      let ordered = self.ordered_nodes(nodes)
      for pc in ordered {
        if self.program[pc] is Save(slot, _) &&
          slot % 2 == 0 &&
          registered.insert_and_check((pc, position)) {
          tops.push((pc, position))
        }
      }
      for pc in ordered {
        guard self.program[pc] is Reference(group, next) else { continue }
        if !cache.contains((pc, position)) {
          let spans : Array[(Int32, Int32)] = []
          for top in tops {
            guard self.program[top.0] is Save(slot, _) && slot == group * 2 else {
              continue
            }
            for right in top.1..<=position {
              if !equal_reference(
                  value,
                  top.1,
                  right,
                  position,
                  self.ignore_case,
                ) {
                break
              }
              let mut closing = -1
              for candidate in log[right].iter() {
                if self.program[candidate].closes(group) &&
                  (
                    closing < 0 ||
                    self.node_order(candidate) < self.node_order(closing)
                  ) {
                  closing = candidate
                }
              }
              if closing < 0 {
                continue
              }
              if self.arrival(value, top, (closing, right), group, true, cache) &&
                self.arrival(
                  value,
                  (closing, right),
                  (pc, position),
                  group,
                  false,
                  cache,
                ) {
                if !spans.contains((top.1, right)) {
                  spans.push((top.1, right))
                }
              }
            }
          }
          if !spans.is_empty() {
            cache[(pc, position)] = spans
          }
        }
        if cache.get((pc, position)) is Some(spans) {
          for (left, right) in spans {
            let destination = position + right - left
            if destination == position {
              self.epsilon_nodes(value, position, self.empty_next[pc], nodes)
            } else {
              schedule(destination, next)
            }
          }
        }
      }
    }
    if nodes
      .iter()
      .any(pc => self.program[pc] is Accept && self.allows(value, pc, position)) &&
      value.accepts(start, position, whole, word) {
      end = Some(position)
    }
    for pc in nodes.iter() {
      if self.byte_next(value, pc, position) is Some(next) {
        schedule(position + 1, next)
      }
    }
  }
  (cache, end, log)
}
