///|
// A normal diff starts each hunk with two decimal addresses separated by a, c or d.
fn normal_operator(text : String) -> Int32? {
  let mut operator = None
  for i in 0..<text.length() {
    match text[i] {
      '0'..<='9' | ',' => ()
      'a' | 'c' | 'd' if operator is None && i > 0 && i + 1 < text.length() =>
        operator = Some(i)
      _ => return None
    }
  }
  operator
}

///|
fn normal_rows(
  input : Array[Line],
  start : Int32,
  count : Int32,
  strip_cr : Bool,
  kind : Char,
  changes : Array[Change],
) -> Int32 raise PatchError {
  let prefix = if kind == '-' { "< " } else { "> " }
  let mut i = start
  for _ in 0..<count {
    guard i < input.length() &&
      input[i].terminated &&
      input[i].value.has_prefix(prefix) else {
      raise PatchError("incomplete normal hunk")
    }
    let text = input[i].text(strip_cr)
    changes.push({
      kind,
      line: { value: text[2:].to_owned(), terminated: true, },
    })
    i += 1
    if i < input.length() &&
      input[i].text(true) == "\\ No newline at end of file" {
      mark_unterminated(changes)
      i += 1
    }
  }
  i
}

///|
fn parse_normal(
  input : Array[Line],
  start : Int32,
  strip_cr : Bool,
) -> (Array[Hunk], Int32) raise PatchError {
  let hunks : Array[Hunk] = []
  let mut i = start
  while i < input.length() {
    let command = input[i].text(true)
    guard normal_operator(command) is Some(op) else { break }
    let (old_start, old_span) = line_range(command[:op])
    let (new_start, new_span) = line_range(command[op + 1:])
    let old_count = if command[op] == 'a' { 0 } else { old_span }
    let new_count = if command[op] == 'd' { 0 } else { new_span }
    if (command[op] != 'a' && old_count == 0) ||
      (command[op] != 'd' && new_count == 0) ||
      (command[op] == 'a' && old_span > 1) ||
      (command[op] == 'd' && new_span > 1) {
      raise PatchError("invalid normal hunk range")
    }
    let changes : Array[Change] = []
    i = normal_rows(input, i + 1, old_count, strip_cr, '-', changes)
    if command[op] == 'c' {
      guard i < input.length() && input[i].text(true) == "---" else {
        raise PatchError("missing normal hunk separator")
      }
      i += 1
    }
    i = normal_rows(input, i, new_count, strip_cr, '+', changes)
    hunks.push({
      old_start,
      old_count,
      new_start,
      new_count,
      changes,
      section: "",
    })
  }
  (hunks, i)
}
