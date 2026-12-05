///|
pub(all) enum Selection {
  Numeric(Int32)
  Symbolic(Int32)
}

///|
pub(all) suberror ModeError {
  Invalid
  ExistingBits
  OmittedClasses
}

///|
pub fn parse(text : String) -> Selection raise ModeError {
  if text is ['0'..<='9', ..] {
    Numeric(parse_octal_mode(text) catch { _ => raise Invalid })
  } else {
    Symbolic(parse_symbolic_mode(text))
  }
}
