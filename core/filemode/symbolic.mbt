///|
priv enum PermissionSource {
  Literal(Int32, conditional_execute~ : Bool)
  Copy(Int32)
  Octal(Int32)
}

///|
priv struct ModeChange {
  classes : Int32
  operator : Char
  permissions : PermissionSource
}

///|
fn symbolic_actions(text : String) -> Array[ModeChange] raise ModeError {
  let actions : Array[ModeChange] = []
  for clause in text.split(",") {
    let chars = clause.iter().to_array()
    let mut classes = 0
    let mut i = 0
    while i < chars.length() {
      match chars[i] {
        'u' => classes = classes | 0o4700
        'g' => classes = classes | 0o2070
        'o' => classes = classes | 0o1007
        'a' => classes = 0o7777
        _ => break
      }
      i += 1
    }
    guard i < chars.length() else { raise Invalid }
    while i < chars.length() {
      let operator = chars[i]
      guard operator is ('=' | '+' | '-') else { raise Invalid }
      i += 1
      let permissions = if i < chars.length() && chars[i] is ('0'..<='7') {
        guard classes == 0 else { raise Invalid }
        let bits = parse_octal_mode(clause[i:].to_owned()) catch {
          _ => raise Invalid
        }
        classes = 0o7777
        i = chars.length()
        PermissionSource::Octal(bits)
      } else if i < chars.length() && chars[i] is ('u' | 'g' | 'o') {
        let shift = match chars[i] {
          'u' => 6
          'g' => 3
          _ => 0
        }
        i += 1
        PermissionSource::Copy(shift)
      } else {
        let mut bits = 0
        let mut conditional_execute = false
        while i < chars.length() {
          match chars[i] {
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
      (if action.operator == '=' { classes } else { selected })
    mode = match action.operator {
      '+' => mode | selected
      '-' => mode & selected.lnot()
      _ => (mode & classes.lnot()) | selected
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
  // Assignment, union and subtracting literals are monotone on permission
  // bit sets. Subtracting a copied class or X can reverse that ordering.
  if actions.any(action => {
      action.operator == '-' &&
      (
        action.permissions is Copy(_) ||
        action.permissions is Literal(_, conditional_execute=true)
      )
    }) {
    for initial in 1..<0o7777 {
      guard apply_symbolic(actions, initial).bits == result else {
        raise ExistingBits
      }
    }
  }
  result
}
