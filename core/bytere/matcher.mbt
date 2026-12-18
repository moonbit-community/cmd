///|
priv struct Thread {
  pc : Int32
  start : Int32
  captures : Array[Int32]
  previous : Array[Int32]
}

///|
#derive(Eq, Hash)
priv struct Tags {
  pc : Int32
  captures : Array[Int32]
  previous : Array[Int32]
}

///|
pub struct Spans {
  start : Int32
  end : Int32
  priv captures : Array[Int32]
}

///|
/// Return the half-open byte range for a participating group, including
/// group zero for the entire match. Empty captures have equal endpoints.
pub fn Spans::group(self : Spans, index : Int32) -> (Int32, Int32)? {
  if index == 0 {
    return Some((self.start, self.end))
  }
  guard index > 0 && index <= self.captures.length() / 2 else { return None }
  let left = self.captures[index * 2 - 2]
  let right = self.captures[index * 2 - 1]
  if left >= 0 && right >= left {
    Some((left, right))
  } else {
    None
  }
}

///|
fn Assertion::holds(
  self : Assertion,
  value : StringView,
  position : Int32,
) -> Bool {
  let left = span_word(value, position - 1)
  let right = span_word(value, position)
  match self {
    Begin => position == 0
    End => position == value.length()
    LineBegin => position == 0 || value[position - 1] == '\n'
    LineEnd => position == value.length() || value[position] == '\n'
    WordBegin => !left && right
    WordEnd => left && !right
    WordBoundary => left != right
    NotWordBoundary => left == right
  }
}

///|
fn Pattern::prefix_at(
  self : Pattern,
  value : StringView,
  position : Int32,
) -> Bool {
  position + self.prefix.length() <= value.length() &&
  value[position:position + self.prefix.length()] == self.prefix
}

///|
fn better(best : Spans?, start : Int32, end : Int32) -> Bool {
  match best {
    None => true
    Some(hit) => start < hit.start || (start == hit.start && end > hit.end)
  }
}

///|
priv enum MatchMode {
  Acceptance
  Span
  Captures
}

///|
fn Pattern::search(
  self : Pattern,
  value : StringView,
  start : Int32,
  whole : Bool,
  word : Bool,
  mode : MatchMode,
) -> Spans? {
  if start < 0 || start > value.length() || (whole && start != 0) {
    return None
  }
  if self.literal is Some(literal) {
    if literal.begin || literal.end {
      let left = if literal.begin {
        0
      } else {
        value.length() - literal.text.length()
      }
      let end = left + literal.text.length()
      return if left >= start &&
        end <= value.length() &&
        (!literal.end || end == value.length()) &&
        value[left:end] == literal.text &&
        accepted(value, left, end, whole, word) {
        Some({ start: left, end, captures: [], })
      } else {
        None
      }
    }
    let mut position = start
    while position <= value.length() {
      guard value[position:].find(literal.text) is Some(offset) else {
        return None
      }
      let left = position + offset
      let end = left + literal.text.length()
      if accepted(value, left, end, whole, word) {
        return Some({ start: left, end, captures: [], })
      }
      position = left + 1
      if whole {
        return None
      }
    }
    return None
  }
  if self.references is Some(refs) {
    for left in start..<=value.length() {
      if self.prefix_at(value, left) {
        match
          refs.reference_result(
            ByteText(value),
            left,
            whole,
            word,
            !(mode is Acceptance),
          ) {
          Matched(hit) => return Some(hit)
          InvalidSelection => return None
          Miss => ()
        }
      }
      if whole {
        break
      }
    }
    return None
  }
  if mode is Captures && self.groups > 0 {
    self.tagged(value, start, whole, word)
  } else {
    self.span_ordinary(value, start, whole, word, false)
  }
}

///|
/// Ordered Thompson threads retain every distinct set of current and previous
/// capture tags when requested. Equal (instruction, both tag sets) at a byte
/// position have identical futures; the earlier eligible start dominates,
/// then the first ordered path wins an equal-length tie.
/// Without backreferences, tags cannot affect acceptance, so span-only searches
/// erase Save operations and visit O(program size) states per byte.
/// Captures can create many distinct tag states; they are never merged merely
/// because their program counters agree.
fn Pattern::tagged(
  self : Pattern,
  value : StringView,
  start : Int32,
  whole : Bool,
  word : Bool,
  start_only~ : Bool = false,
) -> Spans? {
  let mut threads : Array[Thread] = []
  let mut best : Spans? = None
  let mut position = start
  while position <= value.length() {
    // Every possible match starts with this literal prefix. With no live
    // threads there is no intermediate position whose state must be kept.
    if !start_only &&
      threads.is_empty() &&
      best is None &&
      !self.prefix.is_empty() {
      guard value[position:].find(self.prefix) is Some(offset) else { break }
      position += offset
    }
    if best is None &&
      (!start_only || position == start) &&
      (!whole || position == 0) &&
      (!word || !span_word(value, position - 1)) &&
      self.prefix_at(value, position) {
      let captures = Array::make(self.groups * 2, -1)
      threads.push({
        pc: self.entry,
        start: position,
        captures,
        previous: captures,
      })
    }
    let stack : Array[Thread] = []
    for i = threads.length() - 1; i >= 0; i = i - 1 {
      stack.push(threads[i])
    }
    let seen : Set[Tags] = Set([])
    let next_threads : Array[Thread] = []
    while stack.pop() is Some(thread) {
      if best is Some(hit) && thread.start > hit.start {
        continue
      }
      let key = Tags::{
        pc: thread.pc,
        captures: thread.captures,
        previous: thread.previous,
      }
      if !seen.insert_and_check(key) {
        continue
      }
      match self.program[thread.pc] {
        Accept =>
          if accepted(value, thread.start, position, whole, word) &&
            better(best, thread.start, position) {
            best = Some({
              start: thread.start,
              end: position,
              captures: thread.captures,
            })
          }
        Split(first, second) => {
          stack.push({ ..thread, pc: second, })
          stack.push({ ..thread, pc: first, })
        }
        Save(slot, next) => {
          let (captures, previous) = save_tags(
            thread.captures,
            thread.previous,
            slot,
            position,
            false,
          )
          stack.push({ ..thread, pc: next, captures, previous, })
        }
        SaveOptional(group, next) => {
          let (captures, previous) = save_tags(
            thread.captures,
            thread.previous,
            group * 2 + 1,
            position,
            true,
          )
          stack.push({ ..thread, pc: next, captures, previous, })
        }
        Assert(assertion, next) =>
          if assertion.holds(value, position) {
            stack.push({ ..thread, pc: next, })
          }
        Byte(c, next) =>
          if position < value.length() && value[position].to_int() == c {
            next_threads.push({ ..thread, pc: next, })
          }
        Any(next) =>
          if position < value.length() {
            next_threads.push({ ..thread, pc: next, })
          }
        Class(members, next) =>
          if position < value.length() &&
            value[position].to_int() < 256 &&
            members[value[position].to_int()] {
            next_threads.push({ ..thread, pc: next, })
          }
        Reference(_, _) => abort("backreference in ordinary regex program")
      }
    }
    threads = next_threads
    if (best is Some(_) || start_only) && threads.is_empty() {
      break
    }
    position += 1
  }
  best
}

///|
/// GNU regexec.c's update_regs retains the previous complete register set
/// when an optional repeated group finishes empty after an earlier match.
/// Both register sets are part of state identity: restoring the outer group
/// must also undo changes to its nested groups.
fn save_tags(
  captures : Array[Int32],
  previous : Array[Int32],
  slot : Int32,
  position : Int32,
  optional : Bool,
) -> (Array[Int32], Array[Int32]) {
  if slot % 2 == 1 &&
    optional &&
    captures[slot - 1] == position &&
    previous[slot - 1] >= 0 {
    return (previous, previous)
  }
  let updated = captures.copy()
  updated[slot] = position
  if slot % 2 == 0 {
    updated[slot + 1] = -1
  }
  let snapshot = if slot % 2 == 1 && updated[slot - 1] < position {
    updated
  } else {
    previous
  }
  (updated, snapshot)
}
