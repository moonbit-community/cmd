///|
pub struct MergeFormats {
  shows_common : Bool
  priv common_group : Array[FormatOp]
  priv old_group : Array[FormatOp]
  priv new_group : Array[FormatOp]
  priv changed_group : Array[FormatOp]
  priv common_line : Array[FormatOp]
  priv old_line : Array[FormatOp]
  priv new_line : Array[FormatOp]
}

///|
pub fn MergeFormats::new(raw : Map[String, String]) -> MergeFormats {
  let changed = raw.get("changed-group-format")
  let old = raw.get("old-group-format").unwrap_or(changed.unwrap_or("%<"))
  let new = raw.get("new-group-format").unwrap_or(changed.unwrap_or("%>"))
  let common = raw.get("unchanged-group-format").unwrap_or("%=")
  let common_line = raw.get("unchanged-line-format").unwrap_or("%l\n")
  {
    shows_common: !common.is_empty() &&
    !(common == "%=" && common_line.is_empty()),
    common_group: format_program(common, group=true),
    old_group: format_program(old, group=true),
    new_group: format_program(new, group=true),
    changed_group: format_program(
      changed.unwrap_or_else(() => old + new),
      group=true,
    ),
    common_line: format_program(common_line, group=false),
    old_line: format_program(
      raw.get("old-line-format").unwrap_or("%l\n"),
      group=false,
    ),
    new_line: format_program(
      raw.get("new-line-format").unwrap_or("%l\n"),
      group=false,
    ),
  }
}

///|
priv enum FormatScope {
  Group(GroupRange)
  InputLine(Line, Int32)
}

///|
fn FormatScope::value(self : FormatScope, value : FormatValue) -> Int64 {
  let letter = match value {
    Field(letter) => letter
    Number(n) => return n
  }
  let range = match self {
    Group(range) => range
    InputLine(_, number) => return number.to_int64()
  }
  let (first, end) = if letter < b'a' {
    (range.new_start, range.new_end)
  } else {
    (range.old_start, range.old_end)
  }
  match letter {
    b'e' | b'E' => first.to_int64()
    b'f' | b'F' => first.to_int64() + 1
    b'l' | b'L' => end.to_int64()
    b'm' | b'M' => end.to_int64() + 1
    _ => (end - first).to_int64()
  }
}

///|
fn NumberFormat::write(
  self : NumberFormat,
  out : PatchOutput,
  value : Int64,
) -> Unit {
  let base = match self.conversion {
    b'o' => 8
    b'x' | b'X' => 16
    _ => 10
  }
  let digits = if value == 0 && self.precision == Some(0) {
    ""
  } else {
    value.to_string(radix=base)
  }
  let zeros = (self.precision.unwrap_or(0) - digits.length()).max(0)
  let spaces = (self.width - digits.length() - zeros).max(0)
  if !(self.padding is After) {
    let pad = if self.padding is Zeros { b'0' } else { b' ' }
    for _ in 0..<spaces {
      out.bytes.write_byte(pad)
    }
  }
  for _ in 0..<zeros {
    out.bytes.write_byte(b'0')
  }
  out.write_string(
    if self.conversion == b'X' {
      digits.to_upper()
    } else {
      digits
    },
  )
  if self.padding is After {
    for _ in 0..<spaces {
      out.bytes.write_byte(b' ')
    }
  }
}

///|
priv struct MergeOutput {
  formats : MergeFormats
  out : PatchOutput
  left : Array[Line]
  right : Array[Line]
  options : CompareOptions
}

///|
fn MergeOutput::write(
  self : MergeOutput,
  program : Array[FormatOp],
  scope : FormatScope,
) -> Unit {
  let mut i = 0
  while i < program.length() {
    let op = program[i]
    i += 1
    match op {
      Literal(bytes) => self.out.bytes.write_bytesview(bytes)
      Character(byte) => self.out.bytes.write_byte(byte)
      IfDifferent(a, b, target) =>
        if scope.value(a) != scope.value(b) {
          i = target
        }
      Jump(target) => i = target
      Integer(field, fmt) => fmt.write(self.out, scope.value(Field(field)))
      Record(newline~) =>
        if scope is InputLine(line, _) {
          let value = line.output_value(self.options)
          if self.options.expand_tabs {
            self.out.expanded(value, "", self.options)
          } else {
            self.out.bytes.write_bytesview(value)
          }
          if newline && line.terminated {
            self.out.bytes.write_byte(b'\n')
          }
        }
      Lines(source) =>
        if scope is Group(range) {
          let (lines, form, first, end) = match source {
            Deleted =>
              (self.left, self.formats.old_line, range.old_start, range.old_end)
            Inserted =>
              (
                self.right,
                self.formats.new_line,
                range.new_start,
                range.new_end,
              )
            Shared =>
              (
                self.left,
                self.formats.common_line,
                range.old_start,
                range.old_end,
              )
          }
          for n in first..<end {
            self.write(form, InputLine(lines[n], n + 1))
          }
        }
    }
  }
}

///|
pub fn MergeFormats::render(
  self : MergeFormats,
  left : Array[Line],
  right : Array[Line],
  script : EditScript,
  options~ : CompareOptions,
) -> Bytes {
  let output : MergeOutput = {
    formats: self,
    out: PatchOutput::new(),
    left,
    right,
    options,
  }
  script.each_group(left.length(), right.length(), options, (kind, range) => {
    let group = match kind {
      Unchanged => self.common_group
      Old => self.old_group
      New => self.new_group
      Changed => self.changed_group
    }
    output.write(group, Group(range))
  })
  output.out.bytes.to_bytes()
}
