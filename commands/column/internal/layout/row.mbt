///|
priv enum Phase {
  Start
  Leading
  Field
  Trailing
  Separator
  Newline
}

///|
// A row can expand far beyond its input length because of global widths.
// Retain only its fields and a cursor, never a complete padded output row.
pub struct Row {
  priv fields : Array[Field]
  priv columns : Array[DisplayColumn]
  priv separator : Bytes
  priv mut column : Int32
  priv mut phase : Phase
  priv mut bytes : BytesView
  priv mut offset : Int32
  priv mut padding : Int32
}

///|
pub fn Table::row(
  self : Table,
  fields : Array[Field],
  separator : Bytes,
) -> Row {
  {
    fields,
    columns: self.columns,
    separator,
    column: 0,
    phase: Start,
    bytes: b""[:],
    offset: 0,
    padding: 0,
  }
}

///|
pub fn Table::heading(self : Table, separator : Bytes) -> Row? {
  self.headings.map(fields => self.row(fields, separator))
}

///|
pub fn Row::fill(self : Row, output : @buffer.Buffer, limit~ : Int32) -> Bool {
  let spaces = b"                                                                "
  while output.length() < limit {
    let available = limit - output.length()
    match self.phase {
      Start => {
        guard self.columns.get(self.column) is Some(column) else {
          self.phase = Newline
          continue
        }
        let field = self.fields.get(column.source)
        self.bytes = field.map(f => f.data).unwrap_or(b""[:])
        self.offset = 0
        let last = self.column + 1 == self.columns.length()
        self.padding = if last && (!column.right || self.bytes.is_empty()) {
          0
        } else {
          column.width - field.map(f => f.width).unwrap_or(0)
        }
        self.phase = if column.right && self.padding > 0 {
          Leading
        } else {
          Field
        }
      }
      Leading | Trailing => {
        let count = self.padding.min(available).min(spaces.length())
        output.write_bytesview(spaces[:count])
        self.padding -= count
        if self.padding == 0 {
          self.phase = match self.phase {
            Leading => Field
            _ => Separator
          }
        }
      }
      Field => {
        let count = available.min(self.bytes.length() - self.offset)
        output.write_bytesview(self.bytes[self.offset:self.offset + count])
        self.offset += count
        if self.offset == self.bytes.length() {
          self.offset = 0
          self.phase = if self.column + 1 == self.columns.length() {
            Newline
          } else if self.padding > 0 {
            Trailing
          } else {
            Separator
          }
        }
      }
      Separator => {
        let count = available.min(self.separator.length() - self.offset)
        output.write_bytesview(self.separator[self.offset:self.offset + count])
        self.offset += count
        if self.offset == self.separator.length() {
          self.column += 1
          self.phase = Start
        }
      }
      Newline => {
        output.write_byte(b'\n')
        return true
      }
    }
  }
  false
}
