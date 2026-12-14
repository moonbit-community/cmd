///|
priv struct Output {
  buffer : @buffer.Buffer
  mut after_newline : Bool
}

///|
fn Output::write_line(self : Output, line : RawLine) -> Unit {
  if !self.after_newline {
    self.buffer.write_byte(b'\n')
  }
  self.buffer.write_bytesview(line.value)
  if line.terminated {
    self.buffer.write_byte(b'\n')
  }
  self.after_newline = line.terminated
}

///|
fn Output::directive(self : Output, text : String) -> Unit {
  self.write_line({ value: @utf8.encode(text)[:], terminated: true, })
}

///|
fn Hunk::change_group(self : Hunk, start : Int32) -> ArrayView[Change] {
  let mut end = start
  while end < self.changes.length() && self.changes[end].kind != ' ' {
    end += 1
  }
  self.changes[start:end]
}

///|
fn Output::write_hunk(
  self : Output,
  input : Array[RawLine],
  from : Int32,
  position : Int32,
  hunk : Hunk,
  reverse : Bool,
  ifdef : String?,
) -> Int32 {
  let mut cursor = from
  let mut until = position
  let mut i = 0
  while i < hunk.changes.length() {
    if hunk.changes[i].kind == ' ' {
      until += 1
      i += 1
      continue
    }
    for line in input[cursor.min(input.length()):until.min(input.length())] {
      self.write_line(line)
    }
    let group = hunk.change_group(i)
    let mut removed = 0
    for change in group {
      if reversed_kind(change.kind, reverse) == '-' {
        if ifdef is Some(symbol) {
          if removed == 0 {
            self.directive("#ifndef " + symbol)
          }
          self.write_line(change.line.raw())
        }
        removed += 1
      }
    }
    if ifdef is Some(symbol) && removed < group.length() {
      self.directive(if removed == 0 { "#ifdef " + symbol } else { "#else" })
    }
    for change in group {
      if reversed_kind(change.kind, reverse) == '+' {
        self.write_line(change.line.raw())
      }
    }
    if ifdef is Some(_) {
      self.directive("#endif")
    }
    until += removed
    cursor = until
    i += group.length()
  }
  cursor
}

///|
fn Line::raw(self : Line) -> RawLine {
  { value: @bytere.bytes(self.value)[:], terminated: self.terminated, }
}
