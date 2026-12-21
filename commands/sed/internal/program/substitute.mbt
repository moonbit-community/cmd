///|
priv enum Part {
  Literal(StringView)
  Escaped(StringView)
  Group(Int32)
  Case(Char)
}

///|
pub struct Replacement {
  priv parts : Array[Part]
  priv required_groups : Int32
}

///|
pub fn Replacement::parse(raw : String, mode~ : Mode = Gnu) -> Replacement {
  let text = normalize(raw, ReplacementText)
  let parts : Array[Part] = []
  let mut required_groups = 0
  let mut start = 0
  let mut i = 0
  while i < text.length() {
    if text[i] == '&' {
      if start < i {
        parts.push(Literal(text[start:i]))
      }
      parts.push(Group(0))
      i += 1
      start = i
    } else if text[i] == '\\' && i + 1 < text.length() {
      if start < i {
        parts.push(Literal(text[start:i]))
      }
      let escape = text[i + 1]
      i += 2
      start = i
      match escape {
        '0'..<='9' => {
          let n = escape.to_int() - 48
          parts.push(Group(n))
          if mode is Gnu {
            required_groups = required_groups.max(n)
          }
        }
        'l' | 'L' | 'u' | 'U' | 'E' if !(mode is Posix) =>
          parts.push(Case(escape.to_int().unsafe_to_char()))
        _ => parts.push(Escaped(text[i - 1:i]))
      }
    } else {
      i += 1
    }
  }
  if start < i {
    parts.push(Literal(text[start:i]))
  }
  { parts, required_groups, }
}

///|
fn Replacement::expand(
  self : Replacement,
  result : StringBuilder,
  text : String,
  hit : @bytere.Spans,
) -> Unit {
  let mut mode = 'E'
  let mut next = 'E'
  for part in self.parts {
    let chunk = match part {
      Case(c) if c is ('u' | 'l') => {
        next = c
        continue
      }
      Case(c) => {
        mode = c
        next = 'E'
        continue
      }
      Literal(value) | Escaped(value) => value
      Group(i) => {
        guard hit.group(i) is Some((start, end)) else { continue }
        text[start:end]
      }
    }
    if mode == 'E' && next == 'E' {
      result.write_view(chunk)
    } else {
      for ch in chunk {
        result.write_char(
          match (if next == 'E' { mode } else { next }) {
            'u' | 'U' => ch.to_ascii_uppercase()
            'l' | 'L' => ch.to_ascii_lowercase()
            _ => ch
          },
        )
        next = 'E'
      }
    }
  }
}

///|
pub fn substitute(
  re : @bytere.Pattern,
  text : String,
  replacement : Replacement,
  global : Bool,
  occurrence : Int32,
  registers? : StringBuilder,
) -> (String, Bool) {
  let result = StringBuilder()
  let mut search = 0
  let mut copied = 0
  let mut count = 0
  let mut changed = false
  let mut nonempty_end = -1
  while search <= text.length() {
    guard re.find_spans(text, start=search) is Some(hit) else { break }
    if count == 0 && registers is Some(report) {
      write_registers(report, text, hit)
    }
    if hit.start == hit.end && hit.start == nonempty_end {
      search = hit.end + 1
      continue
    }
    count += 1
    let replace = if occurrence == 0 {
      global || count == 1
    } else {
      count == occurrence || (global && count > occurrence)
    }
    if replace {
      result.write_view(text[copied:hit.start])
      replacement.expand(result, text, hit)
      copied = hit.end
      changed = true
      if !global {
        break
      }
    }
    nonempty_end = if hit.end > hit.start { hit.end } else { -1 }
    search = if hit.end == hit.start { hit.end + 1 } else { hit.end }
  }
  if !changed {
    return (text, false)
  }
  result.write_view(text[copied:])
  (result.to_string(), changed)
}
