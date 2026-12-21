///|
/// Debug output uses octal escapes distinct from the l command.
pub fn debug_text(text : String, regex~ : Bool = false) -> String {
  let out = StringBuilder()
  for c in text {
    match c {
      '/' if regex => out.write_string("\\/")
      '\\' => out.write_string("\\\\")
      '\u0007' => out.write_string("\\a")
      '\u000c' => out.write_string("\\f")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      '\u000b' => out.write_string("\\v")
      '\n' => out.write_string("\\n")
      ' '..<='~' => out.write_char(c)
      _ => {
        out.write_string("\\o")
        // GNU's x86_64 build promotes a signed char to unsigned int.
        let value = if c.to_int() >= 128 {
          c.to_int() - 256
        } else {
          c.to_int()
        }
        out.write_string(
          value.reinterpret_as_uint().to_string(radix=8).pad_start(3, '0'),
        )
      }
    }
  }
  out.to_string()
}

///|
fn write_registers(
  out : StringBuilder,
  text : String,
  hit : @bytere.Spans,
) -> Unit {
  out.write_string("MATCHED REGEX REGISTERS\n")
  for i = 0; ; i = i + 1 {
    guard hit.group(i) is Some((start, end)) else { break }
    out <+ "  regex[\{i}] = \{start}-\{end} '"
    out.write_view(text[start:end])
    out.write_string("'\n")
  }
}

///|
fn PatternRef::describe(self : PatternRef) -> String {
  match self {
    Explicit(p) => "/" + debug_text(p.source, regex=true) + "/"
    Previous => "//"
  }
}

///|
fn Address::describe(self : Address) -> String {
  match self {
    Number(n) => n.to_string()
    Every(n, step) => "\{n}~\{step}"
    Last => "$"
    Search(Explicit(p) as re) if p.ignore_case => re.describe() + "I"
    Search(re) => re.describe()
  }
}

///|
fn Translation::describe(self : Translation) -> String {
  let left = StringBuilder()
  let right = StringBuilder()
  if self.profile is CBytes {
    // The single-byte implementation prints only non-identity mappings,
    // sorted by input byte, after duplicate sources have been resolved.
    for i in 0..<256 {
      if self.replacements.get(i) is Some(value) && value[0].to_int() != i {
        left.write_char(i.unsafe_to_char())
        right.write_char(value[0].to_int().unsafe_to_char())
      }
    }
  } else {
    for key, value in self.replacements {
      if key < 0 {
        left.write_char((-1 - key).unsafe_to_char())
      } else {
        left.write_string(@bytere.argument(key.unsafe_to_char().to_string()))
      }
      right.write_string(@bytere.text(value))
    }
  }
  "y/" + left.to_string() + "/" + right.to_string() + "/"
}

///|
pub fn Command::describe(
  self : Command,
  commands : ArrayView[Command],
) -> String {
  let out = StringBuilder()
  if self.first is Some(start) {
    out.write_string(start.describe())
  }
  if self.last is Some(end) {
    match end {
      At(address) => out <+ ",\{address.describe()}"
      After(n) => out <+ ",+\{n}"
      NextMultiple(n) => out <+ ",~\{n}"
      Immediate => out.write_string(",[ADDR-NULL]")
    }
  }
  if self.invert {
    out.write_char('!')
  }
  if self.first is Some(_) {
    out.write_char(' ')
  }
  match self.action {
    Print => out.write_char('p')
    PrintFirst => out.write_char('P')
    Delete => out.write_char('d')
    DeleteFirst => out.write_char('D')
    Number => out.write_char('=')
    Filename => out.write_char('F')
    Clear => out.write_char('z')
    HoldCopy => out.write_char('h')
    HoldAppend => out.write_char('H')
    Get => out.write_char('g')
    GetAppend => out.write_char('G')
    Exchange => out.write_char('x')
    Next => out.write_char('n')
    Join => out.write_char('N')
    Group(_) => out.write_char('{')
    EndGroup => out.write_char('}')
    Label(name) => out <+ ":\{name}"
    Jump(target) | TestJump(target, _) => {
      out.write_char(
        match self.action {
          TestJump(_, true) => 't'
          TestJump(_, false) => 'T'
          _ => 'b'
        },
      )
      if target < commands.length() && commands[target].action is Label(name) {
        out <+ " \{name}"
      }
    }
    List(n) | Quit(n, ..) => {
      out.write_char(
        match self.action {
          Quit(_, flush_cycle=true) => 'q'
          Quit(_, flush_cycle=false) => 'Q'
          _ => 'l'
        },
      )
      if n is Some(value) {
        out <+ " \{value}"
      }
    }
    Append(text) => out <+ "a\\\{text}"
    Change(text) => out <+ "c\\\{text}"
    Insert(text) => out <+ "i\\\{text}"
    Transliterate(table) => out.write_string(table.describe())
    Substitute(re, replacement, global, occurrence, print) => {
      out <+ "s\{re.describe()}"
      let mut mode = 'E'
      let mut shown = 'E'
      for i, part in replacement.parts {
        match part {
          Literal(text) | Escaped(text) => out.write_view(text)
          Group(0) => out.write_char('&')
          Group(n) => out <+ "\\\{n}"
          Case(c) => {
            if c is ('U' | 'L' | 'E') {
              mode = c
            }
            if c != shown && i + 1 < replacement.parts.length() {
              out <+ "\\\{c}"
              shown = c
            }
          }
        }
        if part is (Group(_) | Escaped(_)) &&
          shown != mode &&
          i + 1 < replacement.parts.length() {
          out <+ "\\\{mode}"
          shown = mode
        }
      }
      out.write_char('/')
      if re is Explicit(p) && p.ignore_case {
        out.write_char('i')
      }
      if global {
        out.write_char('g')
      }
      if print {
        out.write_char('p')
      }
      if occurrence > 0 {
        out.write_object(occurrence)
      }
    }
  }
  out.to_string()
}
