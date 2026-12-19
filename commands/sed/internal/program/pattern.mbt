///|
// Strategy: sed-byte-prefilter

///|
pub struct PreparedPattern {
  pattern : @bytere.Pattern
  required : Bytes
  priv source : String
  priv ignore_case : Bool
  priv mut captures_ready : Bool
}

///|
fn PreparedPattern::new(
  pattern : @bytere.Pattern,
  source~ : String = "",
  ignore_case~ : Bool = false,
) -> PreparedPattern {
  {
    pattern,
    required: pattern.record_matcher().required_literal(),
    source,
    ignore_case,
    captures_ready: false,
  }
}

///|
// GNU checks references when it first compiles a pattern with captures.
// An address reaches that point only when reused by an empty s// pattern.
pub fn PreparedPattern::prepare_substitution(
  self : PreparedPattern,
  replacement : Replacement,
) -> Unit raise SedError {
  if self.captures_ready {
    return
  }
  if replacement.required_groups > self.pattern.group_count() {
    fail(
      "invalid reference \\\{replacement.required_groups} on `s' command's RHS",
    )
  }
  self.captures_ready = true
}

///|
// Rejection never establishes a match. Text-only spaces and uncertain literals
// retain the existing capture-aware engine, including multiline semantics.
pub fn PreparedPattern::rejects(self : PreparedPattern, space : Space) -> Bool {
  if self.required.length() < 2 {
    return false
  }
  match space.content {
    Original(bytes) | Cached(bytes, _) => bytes.find(self.required) is None
    Edited(_) => false
  }
}

///|
pub fn PreparedPattern::matches(self : PreparedPattern, space : Space) -> Bool {
  !self.rejects(space) && self.pattern.is_match(space.text())
}
