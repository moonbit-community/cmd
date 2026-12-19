///|
pub(all) enum HunkResult {
  Applied(position~ : Int32, offset~ : Int32, fuzz~ : Int32)
  Rejected(position~ : Int32, output_delta~ : Int32, different_endings~ : Bool)
}

///|
#derive(Eq)
pub(all) enum Operation {
  Create
  Delete
  Modify
}

///|
pub fn Operation::opposite(self : Operation) -> Operation {
  match self {
    Create => Delete
    Delete => Create
    Modify => Modify
  }
}

///|
pub(all) enum ReversePolicy {
  Fixed
  AutoReverse
  SkipReversed
}

///|
#derive(Eq)
pub(all) enum Direction {
  Requested
  Opposite
  Skipped
}

///|
pub(all) struct AppliedPatch {
  direction : Direction
  data : Bytes
  results : Array[HunkResult]
}

///|
fn reversed_kind(kind : Char, reverse : Bool) -> Char {
  if reverse {
    match kind {
      '+' => '-'
      '-' => '+'
      _ => kind
    }
  } else {
    kind
  }
}

///|
fn hunk_context(hunk : Hunk) -> (Int32, Int32) {
  let mut prefix = 0
  while prefix < hunk.changes.length() && hunk.changes[prefix].kind == ' ' {
    prefix += 1
  }
  let mut suffix = 0
  while suffix < hunk.changes.length() &&
        hunk.changes[hunk.changes.length() - suffix - 1].kind == ' ' {
    suffix += 1
  }
  (prefix, suffix)
}

///|
fn hunk_old_lines(hunk : Hunk, reverse : Bool) -> Array[Line] {
  let old = []
  for change in hunk.changes {
    if reversed_kind(change.kind, reverse) != '+' {
      old.push(change.line)
    }
  }
  old
}

///|
fn is_blank(ch : Byte) -> Bool {
  ch == b' ' || ch == b'\t'
}

///|
// Under -l each internal run must have a counterpart. Trailing blanks
// and the final newline may be absent on either side.
fn similar(a : BytesView, b : BytesView) -> Bool {
  let mut i = 0
  let mut j = 0
  while i < a.length() && j < b.length() {
    if is_blank(a[i]) {
      if !is_blank(b[j]) {
        return false
      }
      while i < a.length() && is_blank(a[i]) {
        i += 1
      }
      while j < b.length() && is_blank(b[j]) {
        j += 1
      }
    } else if a[i] == b[j] {
      i += 1
      j += 1
    } else {
      return false
    }
  }
  while i < a.length() && is_blank(a[i]) {
    i += 1
  }
  while j < b.length() && is_blank(b[j]) {
    j += 1
  }
  i == a.length() && j == b.length()
}

///|
priv struct Input {
  lines : Array[Line]
  ignore_whitespace : Bool
}

///|
fn Input::matching_at(
  self : Input,
  old : Array[Line],
  position : Int32,
  prefix : Int32,
  suffix : Int32,
) -> Bool {
  for index in prefix..<(old.length() - suffix) {
    let target = position + index
    if target < 0 || target >= self.lines.length() {
      return false
    }
    let actual = self.lines[target]
    if self.ignore_whitespace {
      if !similar(actual.value, old[index].value) {
        return false
      }
    } else if actual != old[index] {
      return false
    }
  }
  true
}

///|
fn locate_hunk(
  input : Input,
  old : Array[Line],
  start : Int32,
  offset : Int32,
  frozen : Int32,
  prefix : Int32,
  suffix : Int32,
  fuzz : Int32,
) -> Int32? {
  let base = if old.is_empty() { start } else { start - 1 }
  let guessed = base.to_int64() + offset.to_int64()
  if old.is_empty() {
    return if guessed >= frozen.to_int64() && guessed <= 2147483647L {
      Some(guessed.to_int())
    } else {
      None
    }
  }
  let context = prefix.max(suffix)
  let prefix_fuzz = fuzz + prefix - context
  let suffix_fuzz = fuzz + suffix - context
  if prefix_fuzz < 0 && start <= 1 {
    if suffix_fuzz < 0 &&
      (old.length() != input.lines.length() || prefix < frozen) {
      return None
    }
    return if frozen <= prefix &&
      input.matching_at(old, 0, 0, suffix_fuzz.max(0)) {
      Some(0)
    } else {
      None
    }
  }
  if suffix_fuzz < 0 {
    let position = input.lines.length() - old.length()
    return if position >= frozen &&
      input.matching_at(old, position, prefix_fuzz.max(0), 0) {
      Some(position)
    } else {
      None
    }
  }
  let low = frozen.to_int64()
  let high = (input.lines.length() - old.length() + suffix_fuzz).to_int64()
  if low > high {
    return None
  }
  let mut distance = if guessed < low {
    low - guessed
  } else if guessed > high {
    guessed - high
  } else {
    0L
  }
  let maximum = (guessed - low).max(high - guessed)
  while distance <= maximum {
    // GNU chooses a later occurrence before an equally distant earlier one.
    let after = guessed + distance
    if after >= low &&
      after <= high &&
      input.matching_at(old, after.to_int(), prefix_fuzz.max(0), suffix_fuzz) {
      return Some(after.to_int())
    }
    let before = guessed - distance
    if distance != 0L &&
      before >= low &&
      before <= high &&
      input.matching_at(old, before.to_int(), prefix_fuzz.max(0), suffix_fuzz) {
      return Some(before.to_int())
    }
    distance += 1
  }
  None
}

///|
fn different_endings(
  input : Input,
  position : Int32,
  old : Array[Line],
) -> Bool {
  guard !input.lines.is_empty() && position > 0 && old is [first, ..] else {
    return false
  }
  let line = input.lines[position.min(input.lines.length()) - 1]
  (line.terminated && line.value.has_suffix(b"\r")) !=
  (first.terminated && first.value.has_suffix(b"\r"))
}

///|
pub fn apply_hunks(
  data : Bytes,
  hunks : Array[Hunk],
  reverse : Bool,
  max_fuzz : Int32,
  operation~ : Operation = Modify,
  policy~ : ReversePolicy = Fixed,
  ignore_whitespace~ : Bool = false,
  ifdef? : String,
) -> AppliedPatch {
  let input = { lines: lines(data), ignore_whitespace, }
  let output : Output = {
    buffer: @buffer.Buffer(capacity=data.length()),
    after_newline: true,
  }
  let results : Array[HunkResult] = []
  let mut cursor = 0
  let mut offset = 0
  let mut output_delta = 0
  let mut direction = Requested
  for number, hunk in hunks {
    let mut reversed = if direction == Opposite { !reverse } else { reverse }
    let mut start = if reversed { hunk.new_start } else { hunk.old_start }
    let mut old = hunk_old_lines(hunk, reversed)
    let (prefix, suffix) = hunk_context(hunk)
    let mut selected : (Int32, Int32)? = None
    let mut opposite = None
    for fuzz in 0..<=max_fuzz.min(prefix.max(suffix)) {
      if direction == Skipped {
        break
      }
      if locate_hunk(input, old, start, offset, cursor, prefix, suffix, fuzz)
        is Some(position) {
        selected = Some((position, fuzz))
        break
      }
      // Try the opposite direction before increasing fuzz on the first hunk.
      if number == 0 && !(policy is Fixed) {
        if opposite is None {
          opposite = Some(hunk_old_lines(hunk, !reverse))
        }
        let other = opposite.unwrap()
        let other_start = if reverse { hunk.old_start } else { hunk.new_start }
        if locate_hunk(input, other, other_start, 0, 0, prefix, suffix, fuzz)
          is Some(position) {
          if policy is SkipReversed {
            direction = Skipped
          } else {
            direction = Opposite
            reversed = !reverse
            start = other_start
            old = other
            selected = Some((position, fuzz))
          }
          break
        }
      }
    }
    let base = if old.is_empty() { start } else { start - 1 }
    let creating = if direction == Opposite {
      operation == Delete
    } else {
      operation == Create
    }
    if creating && !data.is_empty() && selected is Some((0, _)) {
      selected = None
    }
    guard selected is Some((position, fuzz)) else {
      let position = base + 1 + output_delta
      results.push(
        Rejected(
          position~,
          output_delta~,
          different_endings=different_endings(input, position, old),
        ),
      )
      continue
    }
    offset = position - base
    results.push(Applied(position=position + 1 + output_delta, offset~, fuzz~))
    cursor = output.write_hunk(
      input.lines,
      cursor,
      position,
      hunk,
      reversed,
      ifdef,
    )
    output_delta += if reversed {
      hunk.old_count - hunk.new_count
    } else {
      hunk.new_count - hunk.old_count
    }
  }
  if direction != Skipped {
    for line in input.lines[cursor.min(input.lines.length()):] {
      output.write_line(line)
    }
  }
  { data: output.buffer.to_bytes(), results, direction, }
}
