///|
pub suberror TransformError {
  TransformError(String)
}

///|
priv struct Scope {
  paths : Bool
  hard : Bool
  symbolic : Bool
}

///|
fn Scope::change(self : Scope, flag : Byte) -> Scope? {
  match flag {
    b'r' | b'R' => Some({ ..self, paths: flag == b'r', })
    b'h' | b'H' => Some({ ..self, hard: flag == b'h', })
    b's' | b'S' => Some({ ..self, symbolic: flag == b's', })
    _ => None
  }
}

///|
priv enum Part {
  Literal(Bytes)
  Capture(Int32)
  Case(Byte)
}

///|
priv struct Rule {
  scope : Scope
  pattern : @bytere.Pattern
  replacement : Array[Part]
  global : Bool
  first : Int32
}

///|
pub struct Transforms {
  priv mut scope : Scope
  priv rules : Array[Rule]
}

///|
pub fn Transforms::new() -> Transforms {
  { scope: { paths: true, hard: true, symbolic: true, }, rules: [], }
}

///|
fn delimited(
  input : BytesView,
  delimiter : Byte,
) -> (BytesView, BytesView) raise TransformError {
  for i = 0; i < input.length(); {
    if input[i] == delimiter {
      return (input[:i], input[i + 1:])
    }
    continue i + (if input[i] == b'\\' { 2 } else { 1 })
  }
  raise TransformError("Invalid transform expression")
}

///|
fn digits(input : BytesView) -> (Int32, Int32) {
  let mut n = 0L
  let mut i = 0
  while input.get(i) is Some(b'0'..<=b'9' as digit) {
    n = (n * 10L + (digit.to_int() - 48).to_int64()).min(2147483647L)
    i += 1
  }
  (n.to_int(), i)
}

///|
fn replacement(
  text : BytesView,
  delimiter : Byte,
  groups : Int32,
) -> Array[Part] raise TransformError {
  let parts : Array[Part] = []
  let literal = @buffer.Buffer()
  fn flush() -> Unit {
    if literal.length() > 0 {
      parts.push(Literal(literal.to_bytes()))
      literal.reset()
    }
  }
  for i = 0; i < text.length(); {
    match text[i] {
      b'&' => {
        flush()
        parts.push(Capture(0))
      }
      b'\\' => {
        let c = text[i + 1]
        match c {
          b'0'..<=b'9' => {
            let (group, count) = digits(text[i + 1:])
            guard group <= groups else {
              raise TransformError(
                "Invalid transform replacement: back reference out of range",
              )
            }
            flush()
            parts.push(Capture(group))
            continue i + 1 + count
          }
          b'u' | b'l' | b'U' | b'L' | b'E' => {
            flush()
            parts.push(Case(c))
          }
          _ =>
            literal.write_byte(
              match c {
                b'a' => 7
                b'b' => 8
                b'f' => 12
                b'n' => 10
                b'r' => 13
                b't' => 9
                b'v' => 11
                _ => {
                  if c != delimiter && c != b'\\' && c != b'&' {
                    literal.write_byte(b'\\')
                  }
                  c
                }
              },
            )
        }
        continue i + 2
      }
      c => literal.write_byte(c)
    }
    continue i + 1
  }
  flush()
  parts
}

///|
pub fn Transforms::add(
  self : Transforms,
  expression : String,
) -> Unit raise TransformError {
  let mut input = @utf8.encode(expression)[:]
  while !input.is_empty() {
    if input.has_prefix(b"flags=") {
      let end = input.find(b";").unwrap_or(input.length())
      let mut scope : Scope = { paths: false, hard: false, symbolic: false, }
      for c in input[6:end] {
        guard scope.change(c) is Some(next) else {
          raise TransformError("Unknown transform flag: " + @bytere.text([c]))
        }
        scope = next
      }
      self.scope = scope
      input = input[(end + 1).min(input.length()):]
      continue
    }
    guard input is [b's', delimiter, ..] else {
      raise TransformError("Invalid transform expression")
    }
    let (pattern, rest) = delimited(input[2:], delimiter)
    let (body, tail) = delimited(rest, delimiter)
    let end = tail.find(b";").unwrap_or(tail.length())
    let flags = tail[:end]
    let mut scope = self.scope
    let mut global = false
    let mut extended = false
    let mut ignore_case = false
    let mut first = 1
    for i = 0; i < flags.length(); {
      match flags[i] {
        b'g' => global = true
        b'x' => extended = true
        b'i' => ignore_case = true
        b'0'..<=b'9' => {
          let (n, width) = digits(flags[i:])
          first = n.max(1)
          continue i + width
        }
        c => {
          guard scope.change(c) is Some(next) else {
            raise TransformError(
              "Unknown flag in transform expression: " + @bytere.text([c]),
            )
          }
          scope = next
        }
      }
      continue i + 1
    }
    let regex = @bytere.compile_posix(
      @bytere.text(pattern),
      extended~,
      ignore_case~,
      gnu_extensions=true,
    ) catch {
      err =>
        raise TransformError(
          "Invalid transform expression: " + err.gnu_message(),
        )
    }
    self.rules.push({
      pattern: regex,
      replacement: replacement(body, delimiter, regex.group_count()),
      scope,
      global,
      first,
    })
    input = tail[(end + 1).min(tail.length()):]
  }
}

///|
fn Rule::expand(
  self : Rule,
  output : @buffer.Buffer,
  input : Bytes,
  hit : @bytere.Spans,
) -> Unit raise {
  let mut mode = b'E'
  let mut next = b'E'
  for part in self.replacement {
    let chunk = match part {
      Case(c) if c == b'l' || c == b'u' => {
        next = c
        continue
      }
      Case(c) => {
        mode = c
        next = b'E'
        continue
      }
      Capture(i) => {
        guard hit.group(i) is Some((start, end)) else { continue }
        input[start:end]
      }
      Literal(value) => value[:]
    }
    guard chunk.length() <= @archivefs.MAX_BYTES - output.length() else {
      raise @archivefs.ArchiveError("transformed name exceeds archive limit")
    }
    if mode == b'E' && next == b'E' {
      output.write_bytesview(chunk)
    } else {
      for c in chunk {
        output.write_byte(
          match (if next == b'E' { mode } else { next }) {
            b'U' | b'u' if c is (b'a'..<=b'z') => (c.to_int() - 32).to_byte()
            b'L' | b'l' if c is (b'A'..<=b'Z') => (c.to_int() + 32).to_byte()
            _ => c
          },
        )
        next = b'E'
      }
    }
  }
}

///|
fn Rule::apply(self : Rule, input : Bytes) -> Bytes raise {
  let text = @bytere.text(input)
  let output = @buffer.Buffer()
  let mut copied = 0
  let mut count = 0
  for start = 0, previous_end = -1; start <= input.length(); {
    guard self.pattern.find_spans(text, start~) is Some(hit) else { break }
    // Only an empty match immediately after a nonempty one can repeat its end.
    if hit.end == previous_end {
      continue hit.end + 1, previous_end
    }
    count += 1
    if count >= self.first {
      output.write_bytesview(input[copied:hit.start])
      self.expand(output, input, hit)
      copied = hit.end
      if !self.global {
        break
      }
    }
    continue hit.end + (if hit.start == hit.end { 1 } else { 0 }), hit.end
  }
  if count < self.first {
    return input
  }
  output.write_bytesview(input[copied:])
  output.to_bytes()
}

///|
fn Transforms::apply(
  self : Transforms,
  input : String,
  includes : (Scope) -> Bool,
) -> String raise {
  guard !self.rules.is_empty() else { return input }
  let mut data = @utf8.encode(input)
  for rule in self.rules {
    if includes(rule.scope) {
      data = rule.apply(data)
    }
  }
  @utf8.decode(data, ignore_bom=false) catch {
    _ => raise @archivefs.ArchiveError("transformed name is not valid UTF-8")
  }
}
