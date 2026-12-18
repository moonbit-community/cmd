///|
priv enum PermissionSource {
  Literal(Int32, conditional_execute~ : Bool)
  Copy(Int32)
  Octal(Int32)
}

///|
priv enum Operation {
  Assign
  Add
  Remove
}

///|
priv struct ModeChange {
  classes : Int32
  operator : Operation
  permissions : PermissionSource
}

///|
fn symbolic_actions(text : String) -> Array[ModeChange] raise ModeError {
  let actions : Array[ModeChange] = []
  for clause in text.split(",") {
    let mut classes = 0
    let mut i = 0
    while i < clause.length() {
      match clause[i] {
        'u' => classes = classes | 0o4700
        'g' => classes = classes | 0o2070
        'o' => classes = classes | 0o1007
        'a' => classes = 0o7777
        _ => break
      }
      i += 1
    }
    guard i < clause.length() else { raise Invalid }
    while i < clause.length() {
      let operator = match clause[i] {
        '=' => Assign
        '+' => Add
        '-' => Remove
        _ => raise Invalid
      }
      i += 1
      let permissions = match clause.get(i) {
        Some('0'..<='7') => {
          guard classes == 0 else { raise Invalid }
          let bits = octal(clause[i:])
          classes = 0o7777
          i = clause.length()
          PermissionSource::Octal(bits)
        }
        Some('u' | 'g' | 'o' as source) => {
          i += 1
          Copy(
            match source {
              'u' => 6
              'g' => 3
              _ => 0
            },
          )
        }
        _ => {
          let mut bits = 0
          let mut conditional_execute = false
          while i < clause.length() {
            match clause[i] {
              '=' | '+' | '-' => break
              'r' => bits = bits | 0o444
              'w' => bits = bits | 0o222
              'x' => bits = bits | 0o111
              's' => bits = bits | 0o6000
              't' => bits = bits | 0o1000
              'X' => conditional_execute = true
              _ => raise Invalid
            }
            i += 1
          }
          Literal(bits, conditional_execute~)
        }
      }
      actions.push({ classes, operator, permissions, })
    }
  }
  actions
}

///|
fn apply_symbolic(
  actions : Array[ModeChange],
  initial : Int32,
  directory~ : Bool = false,
) -> Adjustment {
  let mut mode = initial
  let mut affected = 0
  for action in actions {
    let bits = match action.permissions {
      Octal(bits) => bits
      Copy(shift) => ((mode >> shift) & 7) * 0o111
      Literal(bits, conditional_execute~) =>
        if conditional_execute && (directory || (mode & 0o111) != 0) {
          bits | 0o111
        } else {
          bits
        }
    }
    let classes = if action.classes == 0 { 0o7777 } else { action.classes }
    let classes = if directory && !(action.permissions is Octal(_)) {
      classes & (0o1777 | bits)
    } else {
      classes
    }
    let selected = classes & bits
    affected = affected |
      (if action.operator is Assign { classes } else { selected })
    mode = match action.operator {
      Add => mode | selected
      Remove => mode & selected.lnot()
      Assign => (mode & classes.lnot()) | selected
    }
  }
  { bits: mode, affected, }
}

///|
fn parse_symbolic_mode(text : String) -> Int32 raise ModeError {
  let actions = symbolic_actions(text)
  if actions.any(action => action.classes == 0) {
    raise OmittedClasses
  }
  let result = apply_symbolic(actions, 0).bits
  guard apply_symbolic(actions, 0o7777).bits == result else {
    raise ExistingBits
  }
  // Only subtracting a copied class can break monotonicity. Removing X
  // simply clears the selected execute bits, even if none were set.
  if actions.any(a => a.operator is Remove && a.permissions is Copy(_)) {
    // Each r, w or x result depends only on the three input bits in that
    // column. Vary all columns together. The two endpoints above also cover
    // set-ID and sticky bits, which can never be copied.
    for initial in [0o700, 0o070, 0o007, 0o770, 0o707, 0o077] {
      guard apply_symbolic(actions, initial).bits == result else {
        raise ExistingBits
      }
    }
  }
  result
}
