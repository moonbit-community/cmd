///|
priv enum Phase {
  Start
  Leading
  FieldBytes
  Trailing
  Separator
  OverflowBreak
  HiddenSeparator
  Newline
}

///|
// Pause inside a field, separator or padding without materializing a padded row.
pub struct Row {
  priv fields : Array[Field]
  priv table : Table
  priv separator : Bytes
  priv walk : TreeWalk?
  priv mut prefix : Field?
  priv mut guides : Field?
  priv mut remaining : Map[Int32, Field]?
  priv mut continued : Bool
  priv mut skipped : Int32
  priv mut blank_through : Int32
  priv mut column : Int32
  priv mut phase : Phase
  priv mut after_field : Phase
  priv mut bytes : BytesView
  priv mut offset : Int32
  priv mut padding : Int32
  priv header : Bool
  mut lines : Int32
}

///|
pub fn Table::row(
  self : Table,
  fields : Array[Field],
  separator : Bytes,
  walk~ : TreeWalk? = None,
) -> Row {
  self.start_row(fields, separator, walk, false)
}

///|
fn Table::start_row(
  self : Table,
  fields : Array[Field],
  separator : Bytes,
  walk : TreeWalk?,
  header : Bool,
) -> Row {
  {
    fields,
    table: self,
    separator,
    walk,
    header,
    prefix: None,
    guides: None,
    remaining: None,
    continued: false,
    blank_through: -1,
    skipped: 0,
    column: 0,
    phase: Start,
    after_field: Separator,
    bytes: b""[:],
    offset: 0,
    padding: 0,
    lines: 0,
  }
}

///|
pub fn Table::heading(self : Table, separator : Bytes) -> Row? {
  self.headings.map(fields => self.start_row(fields, separator, None, true))
}

///|
fn Row::art(self : Row, source : Int32, blank~ : Bool) -> Field {
  guard self.walk is Some(walk) && walk.tree.display == Some(source) else {
    return Field::empty()
  }
  if blank {
    if self.guides is Some(art) {
      return art
    }
    let art = walk.art(self.table.profile, guides=true)
    self.guides = Some(art)
    art
  } else {
    if self.prefix is Some(art) {
      return art
    }
    let art = walk.art(self.table.profile, guides=false)
    self.prefix = Some(art)
    art
  }
}

///|
fn Row::display(self : Row, col : DisplayColumn, field : Field) -> Field {
  let prefix = self.art(col.source, blank=false)
  if col.overflow is Whole || prefix.width + field.width <= col.width {
    return prefix.before(field)
  }
  let shown = if prefix.width > col.width {
    prefix.clip(col.width, self.table.profile)
  } else {
    prefix.before(field.clip(col.width - prefix.width, self.table.profile))
  }
  if col.overflow is Wrap && !self.header {
    let advance = shown.wrap_advance()
    if advance > 0 && advance < field.data.length() {
      let rest = field.data[advance:]
      let consumed = table_width(field.data[:advance], self.table.profile)
      let pending = self.remaining.unwrap_or_else(() => Map([]))
      pending[col.source] = {
        data: rest,
        width: (field.width - consumed).max(0),
      }
      self.remaining = Some(pending)
    }
  }
  shown
}

///|
fn Row::start_cell(self : Row, col : DisplayColumn) -> Unit {
  let padding_only = self.column <= self.blank_through
  let field = if padding_only {
    None
  } else if self.continued {
    let pending = self.remaining.unwrap()
    let value = pending.get(col.source)
    pending.remove(col.source)
    value
  } else {
    Some(self.fields.get(col.source).unwrap_or_else(Field::empty))
  }
  let shown = match field {
    Some(field) => self.display(col, field)
    None => self.art(col.source, blank=true)
  }
  let last = self.column + 1 == self.table.columns.length()
  let right = col.right &&
    !self.continued &&
    !padding_only &&
    !shown.data.is_empty()
  self.bytes = shown.data
  self.offset = 0
  self.padding = if last && !self.table.maxout && !right {
    0
  } else {
    (col.width - shown.width).max(0)
  }
  self.after_field = if !self.continued &&
    !padding_only &&
    !right &&
    col.overflow is Whole &&
    shown.width > col.width &&
    (!last || self.table.maxout) {
    OverflowBreak
  } else if last {
    Newline
  } else {
    Separator
  }
  self.phase = if right && self.padding > 0 { Leading } else { FieldBytes }
}

///|
pub fn Row::fill(self : Row, output : @buffer.Buffer, limit~ : Int32) -> Bool {
  let spaces = b"                                                                "
  while output.length() < limit {
    let available = limit - output.length()
    match self.phase {
      Start =>
        if self.table.columns.get(self.column) is Some(column) {
          if self.column <= self.blank_through {
            let previous = if self.column == 0 {
              -1
            } else {
              self.table.columns[self.column - 1].position
            }
            self.skipped = column.position - previous - 1
          }
          if self.skipped > 0 {
            self.offset = 0
            self.phase = HiddenSeparator
          } else {
            self.start_cell(column)
          }
        } else {
          self.phase = Newline
        }
      Leading | Trailing => {
        let count = self.padding.min(available).min(spaces.length())
        output.write_bytesview(spaces[:count])
        self.padding -= count
        if self.padding == 0 {
          self.phase = match self.phase {
            Leading => FieldBytes
            _ => self.after_field
          }
        }
      }
      FieldBytes => {
        let count = available.min(self.bytes.length() - self.offset)
        output.write_bytesview(self.bytes[self.offset:self.offset + count])
        self.offset += count
        if self.offset == self.bytes.length() {
          self.offset = 0
          self.phase = if self.padding > 0 {
            Trailing
          } else {
            self.after_field
          }
        }
      }
      HiddenSeparator | Separator => {
        let count = available.min(self.separator.length() - self.offset)
        output.write_bytesview(self.separator[self.offset:self.offset + count])
        self.offset += count
        if self.offset == self.separator.length() {
          if self.phase is HiddenSeparator {
            self.skipped -= 1
            self.offset = 0
            if self.skipped == 0 {
              self.start_cell(self.table.columns[self.column])
            }
          } else {
            self.column += 1
            self.phase = Start
          }
        }
      }
      OverflowBreak | Newline => {
        output.write_byte(b'\n')
        self.lines += 1
        if self.phase is OverflowBreak {
          self.blank_through = self.column
        } else if self.remaining is Some(pending) && !pending.is_empty() {
          self.continued = true
          self.blank_through = -1
        } else {
          return true
        }
        self.column = 0
        self.phase = Start
      }
    }
  }
  false
}
