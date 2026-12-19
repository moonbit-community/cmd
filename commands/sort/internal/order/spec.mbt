///|
fn byte_is_alphanumeric(byte : Byte) -> Bool {
  byte is (b'0'..<=b'9' | b'a'..<=b'z' | b'A'..<=b'Z')
}

///|
pub fn mode_from_flags(flags : Int32) -> CompareMode {
  for mode in [Random, Numeric, GeneralNumeric, HumanNumeric, Month, Version] {
    if (flags & ordering_flag(mode)) != 0 {
      return mode
    }
  }
  Lexical
}

///|
pub fn ordering_flag(mode : CompareMode) -> Int32 {
  match mode {
    Numeric => 1
    GeneralNumeric => 2
    HumanNumeric => 4
    Month => 8
    Random => 16
    Version => 32
    Lexical => 0
  }
}

///|
fn add_ordering(modifiers : Modifiers, mode : CompareMode) -> Unit {
  modifiers.ordering_modes = modifiers.ordering_modes | ordering_flag(mode)
}

///|
pub fn validate_ordering(modifiers : Modifiers) -> Unit raise CliError {
  let modes = modifiers.ordering_modes & 31
  if (modes & (modes - 1)) == 0 {
    return
  }
  let flags = StringBuilder()
  if modifiers.ignore_leading_blanks {
    flags.write_char('b')
  }
  if modifiers.dictionary_order {
    flags.write_char('d')
  }
  if modifiers.fold_case {
    flags.write_char('f')
  }
  if (modifiers.ordering_modes & 2) != 0 {
    flags.write_char('g')
  }
  if (modifiers.ordering_modes & 4) != 0 {
    flags.write_char('h')
  }
  if modifiers.ignore_nonprinting {
    flags.write_char('i')
  }
  if (modifiers.ordering_modes & 8) != 0 {
    flags.write_char('M')
  }
  if (modifiers.ordering_modes & 1) != 0 {
    flags.write_char('n')
  }
  if (modifiers.ordering_modes & 16) != 0 {
    flags.write_char('R')
  }
  if modifiers.reverse {
    flags.write_char('r')
  }
  if (modifiers.ordering_modes & 32) != 0 {
    flags.write_char('V')
  }
  raise CliError("sort: options '-\{flags.to_string()}' are incompatible")
}

///|
fn parse_position(
  text : StringView,
  spec : String,
  modifiers : Modifiers,
  end_position : Bool,
) -> (Position, Bool) raise CliError {
  let mut index = 0
  while index < text.length() && text[index] is ('0'..<='9') {
    index += 1
  }
  if index == 0 {
    raise CliError("sort: invalid field specification: '\{spec}'")
  }
  let field = @string.parse_int(text[0:index]) catch {
    _ => raise CliError("sort: invalid field specification: '\{spec}'")
  }
  if field < 1 {
    raise CliError("sort: field number is zero: '\{spec}'")
  }
  let mut character = if end_position { 0 } else { 1 }
  if index < text.length() && text[index] is '.' {
    index += 1
    let start = index
    while index < text.length() && text[index] is ('0'..<='9') {
      index += 1
    }
    if start == index {
      raise CliError("sort: invalid number after '.': '\{spec}'")
    }
    character = @string.parse_int(text[start:index]) catch {
      _ => raise CliError("sort: invalid field specification: '\{spec}'")
    }
    if !end_position && character == 0 {
      raise CliError("sort: character offset is zero: '\{spec}'")
    }
  }
  let mut skip_blanks = false
  for modifier in text[index:] {
    match modifier {
      'b' => skip_blanks = true
      'd' => modifiers.dictionary_order = true
      'f' => modifiers.fold_case = true
      'g' => add_ordering(modifiers, GeneralNumeric)
      'h' => add_ordering(modifiers, HumanNumeric)
      'i' => modifiers.ignore_nonprinting = true
      'M' => add_ordering(modifiers, Month)
      'n' => add_ordering(modifiers, Numeric)
      'R' => add_ordering(modifiers, Random)
      'r' => modifiers.reverse = true
      'V' => add_ordering(modifiers, Version)
      _ =>
        raise CliError(
          "sort: invalid field specification modifier: '\{modifier}'",
        )
    }
  }
  ({ field, character, skip_blanks, }, index != text.length())
}

///|
pub fn parse_key(
  spec : String,
  inherited : Modifiers,
) -> KeySpec raise CliError {
  let (first, last) = match spec.split_once(",") {
    Some((first, last)) => {
      guard !last.is_empty() && !last.contains(",") else {
        raise CliError("sort: invalid key specification: '\{spec}'")
      }
      (first, Some(last))
    }
    None => (spec[:], None)
  }
  if first.is_empty() {
    raise CliError("sort: invalid key specification: '\{spec}'")
  }
  let flags : Modifiers = {
    ignore_leading_blanks: false,
    dictionary_order: false,
    fold_case: false,
    ignore_nonprinting: false,
    mode: Lexical,
    ordering_modes: 0,
    reverse: false,
  }
  let (start, start_local) = parse_position(first, spec, flags, false)
  let (end, end_local) = match last {
    Some(text) => {
      let (position, has_flags) = parse_position(text, spec, flags, true)
      (Some(position), has_flags)
    }
    None => (None, false)
  }
  // Any local modifier replaces the global flags. Only b is positional.
  if start_local || end_local {
    flags.mode = mode_from_flags(flags.ordering_modes)
    return { start, end, modifiers: flags, }
  }
  if inherited.ignore_leading_blanks {
    let skip = fn(p : Position) { { ..p, skip_blanks: true, } }
    return {
      start: skip(start),
      end: end.map(skip),
      modifiers: { ..inherited, ignore_leading_blanks: false, },
    }
  }
  { start, end, modifiers: inherited, }
}
