///|
priv struct JoinOutput {
  writer : @stream.BlockWriter
  buffer : @buffer.Buffer
  field1 : Int32
  field2 : Int32
  separator : Byte
  empty : Bytes
  format : Array[(Int32, Int32)]
  widths : (Int32, Int32)?
  delimiter : Byte
}

///|
fn JoinOutput::field(self : JoinOutput, value : BytesView) -> Unit {
  if value.is_empty() {
    self.buffer.write_bytesview(self.empty)
  } else {
    self.buffer.write_bytesview(value)
  }
}

///|
fn JoinOutput::rest(
  self : JoinOutput,
  fields : Array[BytesView],
  width : Int32,
  key : Int32,
) -> Unit {
  for i in 0..<width {
    if i != key - 1 {
      self.buffer.write_byte(self.separator)
      self.field(fields.get(i).unwrap_or(b""[:]))
    }
  }
}

///|
async fn JoinOutput::write(
  self : JoinOutput,
  left : JoinRow?,
  right : JoinRow?,
) -> Unit {
  let first = match left {
    Some(row) => row.fields
    None => []
  }
  let second = match right {
    Some(row) => row.fields
    None => []
  }
  let key = match (left, right) {
    (Some(row), _) | (_, Some(row)) => row.key
    _ => return
  }
  self.buffer.reset()
  if self.format.is_empty() {
    self.field(key)
    let (a, b) = self.widths.unwrap_or((first.length(), second.length()))
    self.rest(first, a, self.field1)
    self.rest(second, b, self.field2)
  } else {
    for i, item in self.format {
      if i > 0 {
        self.buffer.write_byte(self.separator)
      }
      let (file, field) = item
      match file {
        0 => self.field(key)
        1 => self.field(first.get(field - 1).unwrap_or(b""[:]))
        _ => self.field(second.get(field - 1).unwrap_or(b""[:]))
      }
    }
  }
  self.buffer.write_byte(self.delimiter)
  self.writer.write(self.buffer.to_bytes())
}
