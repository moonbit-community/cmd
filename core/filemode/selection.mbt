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
/// Select a numeric mode or a regular-file expression whose result does
/// not depend on the old permission bits or on the process umask.
pub fn parse(text : String) -> Selection raise ModeError {
  if text is ['0'..<='9', ..] {
    Numeric(parse_octal_mode(text) catch { _ => raise Invalid })
  } else {
    Symbolic(parse_symbolic_mode(text))
  }
}

///|
pub struct Adjustment {
  bits : Int32
  affected : Int32
}

///|
/// Apply a mode to a new entry starting with its default bits and a zero umask.
/// A directory always satisfies X and retains unmentioned set-ID bits.
///
/// ```mbt check
/// test {
///   assert_eq(@filemode.creation("u=rw,g=u,o+X", directory=true).bits, 0o661)
/// }
/// ```
pub fn creation(
  text : String,
  directory~ : Bool,
  initial~ : Int32 = 0,
) -> Adjustment raise ModeError {
  if text is ['0'..<='9', ..] {
    let bits = parse_octal_mode(text) catch { _ => raise Invalid }
    let affected = if directory && text.length() < 5 {
      0o1777 | bits
    } else {
      0o7777
    }
    { bits: bits | (initial & affected.lnot()), affected, }
  } else {
    apply_symbolic(symbolic_actions(text), initial, directory~)
  }
}
