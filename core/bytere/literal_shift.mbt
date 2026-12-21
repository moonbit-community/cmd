///|
/// Wu-Manber style two-byte shifts over the shortest literal prefix. Hash
/// collisions only lower shifts or add verification candidates, never skip a
/// possible start. All candidates at a start are verified for longest selection.
priv struct LiteralShift {
  minimum : Int32
  shifts : FixedArray[Int32]
  buckets : Map[Int32, Array[Bytes]]
}

///|
// Search outcomes are not spans until every candidate start has been resolved.
priv enum LiteralOutcome {
  Found
  Resume
  Absent
}

///|
#valtype
priv struct LiteralSearch {
  outcome : LiteralOutcome
  start : Int32
  end : Int32
}

///|
fn LiteralSearch::span(self : LiteralSearch) -> (Int32, Int32)? {
  match self.outcome {
    Found => Some((self.start, self.end))
    Absent => None
    Resume => abort("unresolved literal handoff")
  }
}

///|
#inline
fn pair_hash(first : Byte, second : Byte) -> Int32 {
  ((first.to_int() << 4) ^ second.to_int()) & 4095
}

///|
fn LiteralPlan::shift(patterns : Array[Bytes], minimum : Int32) -> LiteralPlan {
  let shifts = FixedArray::make(4096, minimum - 1)
  let buckets : Map[Int32, Array[Bytes]] = Map([])
  for pattern in patterns {
    for index in 1..<minimum {
      let key = pair_hash(pattern[index - 1], pattern[index])
      shifts[key] = shifts[key].min(minimum - 1 - index)
    }
    let key = pair_hash(pattern[minimum - 2], pattern[minimum - 1])
    match buckets.get(key) {
      Some(group) => group.push(pattern)
      None => buckets[key] = [pattern]
    }
  }
  let shift = LiteralShift::{ minimum, shifts, buckets, }
  // Only dense buckets can justify switching. Retain a snapshot until the
  // first construction attempt, independent of later caller mutations.
  let fallback = if buckets.values().any(group => group.length() > 4) {
    LiteralFallback::Pending(patterns.copy())
  } else {
    Disabled
  }
  Shift(shift, fallback)
}

///|
fn LiteralShift::find(
  self : LiteralShift,
  value : BytesView,
  start : Int32,
  first_only : Bool,
  allow_switch~ : Bool,
) -> LiteralSearch {
  if start < 0 || self.minimum > value.length() - start {
    return { outcome: Absent, start: 0, end: 0, }
  }
  let mut position = start + self.minimum - 1
  let mut window_start = position
  let mut checks = 0
  while position < value.length() {
    let key = pair_hash(value[position - 1], value[position])
    let shift = self.shifts[key]
    if shift > 0 {
      if shift >= value.length() - position {
        break
      }
      position += shift
      continue
    }
    let left = position - self.minimum + 1
    let mut length = 0
    if self.buckets.get(key) is Some(group) {
      if allow_switch {
        if position - window_start >= LITERAL_SHIFT_DENSITY_WINDOW_BYTES {
          window_start = position
          checks = 0
        }
        checks += group.length()
      }
      for pattern in group {
        if pattern.length() > length &&
          pattern.length() <= value.length() - left &&
          value[left:left + pattern.length()] == pattern[:] {
          if first_only {
            return {
              outcome: Found,
              start: left,
              end: left + pattern.length(),
            }
          }
          length = pattern.length()
        }
      }
    }
    if length > 0 {
      return { outcome: Found, start: left, end: left + length, }
    }
    // All candidate starts through `left` are resolved. The counter only
    // chooses an engine; it never establishes a match or skips an unchecked start.
    if allow_switch &&
      checks >= LITERAL_SHIFT_MINIMUM_CHECKS &&
      checks > (position - window_start + 1) * 4 {
      return { outcome: Resume, start: left + 1, end: 0, }
    }
    position += 1
  }
  { outcome: Absent, start: 0, end: 0, }
}
