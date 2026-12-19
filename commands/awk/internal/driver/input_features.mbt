///|
priv struct InputFeatures {
  separator : Bool
  main_getline : Bool
  redirect_stdin : Bool
}

///|
priv enum InputPlan {
  Feed
  PullFiles
  PullStdin
  StageBeforeBegin
}

///|
fn Invocation::input_plan(
  self : Invocation,
  needs_input : Bool,
) -> InputPlan raise {
  let features = input_features(self.program)
  if !self.csv &&
    !features.separator &&
    !features.main_getline &&
    !features.redirect_stdin &&
    !self.assignments.any(pair => pair.0 is ("RS" | "INPUTMODE")) &&
    (
      self.exec ||
      !self.operands.any(arg => {
        arg.has_prefix("RS=") || arg.has_prefix("INPUTMODE=")
      })
    ) {
    return Feed
  }
  // The evaluator's pull reader interprets assignments in ARGV internally.
  if self.exec &&
    (needs_input || features.main_getline) &&
    self.operands.any(arg => assignment(arg) is Some(_)) {
    raise Failure(
      "--exec cannot read assignment-shaped file names with CSV, custom RS or main getline",
    )
  }
  let uses_stdin = self.operands.any(@streams.is_stdin) ||
    self.operands.all(arg => {
      arg.is_empty() || (!self.exec && assignment(arg) is Some(_))
    }) ||
    self.program.contains("ARGV")
  if features.redirect_stdin || (uses_stdin && features.main_getline) {
    StageBeforeBegin
  } else if uses_stdin {
    PullStdin
  } else {
    PullFiles
  }
}

///|
fn skip_blanks(program : String, start : Int32) -> Int32 {
  let mut at = start
  while at < program.length() && program[at] is (' ' | '\t') {
    at += 1
  }
  at
}

///|
fn identifier_unit(unit : UInt16) -> Bool {
  (unit >= 0x41 && unit <= 0x5a) ||
  (unit >= 0x61 && unit <= 0x7a) ||
  (unit >= 0x30 && unit <= 0x39) ||
  unit == 0x5f
}

///|
// The evaluator offers both record-at-a-time and synchronous pull interfaces.
// Prefer streaming unless an identifier can observe a record separator or read
// main input. A possible identifier inside a literal can conservatively select pull.
fn input_features(program : String) -> InputFeatures {
  let mut record_separator = false
  let mut main_getline = false
  let mut redirect_stdin = false
  let mut i = 0
  while i < program.length() {
    if !identifier_unit(program[i]) {
      i += 1
      continue
    }
    let start = i
    while i < program.length() && identifier_unit(program[i]) {
      i += 1
    }
    match program[start:i] {
      "RS" | "RT" | "INPUTMODE" => record_separator = true
      "getline" => {
        let mut at = skip_blanks(program, i)
        while at < program.length() && identifier_unit(program[at]) {
          at += 1
        }
        at = skip_blanks(program, at)
        if at >= program.length() || program[at] != 0x3c {
          main_getline = true
        } else {
          let source = program[skip_blanks(program, at + 1):]
          if !source.has_prefix("\"") ||
            source.has_prefix("\"-\"") ||
            source.has_prefix("\"/dev/stdin\"") {
            redirect_stdin = true
          }
        }
      }
      _ => ()
    }
  }
  { separator: record_separator, main_getline, redirect_stdin, }
}
