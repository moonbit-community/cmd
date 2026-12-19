///|
// Strategy: comm-borrowed-merge

///|
priv enum Cursor {
  NeedRecord(BytesView?)
  Ready(BytesView)
  End
}

///|
priv struct CommInput {
  records : @stream.RecordReader
  mut batch : @stream.RecordBatch?
  mut cursor : Cursor
  mut descending : Bool
  mut warned : Bool
}

///|
fn CommInput::new(reader : &@io.BinaryReader, delimiter : Byte) -> CommInput {
  {
    records: @stream.RecordReader::from_binary(reader, delimiter~),
    batch: None,
    cursor: NeedRecord(None),
    descending: false,
    warned: false,
  }
}

///|
// Views retain immutable storage across refills.
fn CommInput::advance(self : CommInput, previous : BytesView?) -> Bool {
  guard self.batch is Some(batch) && batch.next() is Some(record) else {
    return false
  }
  self.descending = previous is Some(old) &&
    old.lexical_compare(record.data) > 0
  self.cursor = Ready(record.data)
  true
}

///|
priv enum CommAction {
  Read(CommInput, String)
  Warn(CommInput, String)
  Flush
  Done
}

///|
priv struct CommMerge {
  left : CommInput
  right : CommInput
  hide1 : Bool
  hide2 : Bool
  hide3 : Bool
  order_mode : @compare.OrderCheck
  record_delimiter : Byte
  prefix2 : Bytes
  prefix3 : Bytes
  output : @buffer.Buffer
  mut unpairable : Bool
  mut count1 : Int64
  mut count2 : Int64
  mut count3 : Int64
}

///|
fn CommMerge::pump(self : CommMerge) -> CommAction {
  for ;; {
    let (column, line) = match (self.left.cursor, self.right.cursor) {
      (NeedRecord(previous), _) => {
        if !self.left.advance(previous) {
          return Read(self.left, "file 1")
        }
        if self.should_warn(self.left) {
          return Warn(self.left, "file 1")
        }
        continue
      }
      (_, NeedRecord(previous)) => {
        if !self.right.advance(previous) {
          return Read(self.right, "file 2")
        }
        if self.should_warn(self.right) {
          return Warn(self.right, "file 2")
        }
        continue
      }
      (Ready(a), Ready(b)) => {
        let order = a.lexical_compare(b)
        if order < 0 {
          (1, a)
        } else if order > 0 {
          (2, b)
        } else {
          (3, a)
        }
      }
      (Ready(a), End) => (1, a)
      (End, Ready(b)) => (2, b)
      (End, End) => return Done
    }
    let visible = match column {
      1 => {
        self.unpairable = true
        self.count1 += 1
        self.left.cursor = NeedRecord(Some(line))
        !self.hide1
      }
      2 => {
        self.unpairable = true
        self.count2 += 1
        self.right.cursor = NeedRecord(Some(line))
        if !self.hide2 {
          self.output.write_bytesview(self.prefix2)
        }
        !self.hide2
      }
      _ => {
        self.count3 += 1
        self.left.cursor = NeedRecord(Some(line))
        self.right.cursor = NeedRecord(Some(line))
        if !self.hide3 {
          self.output.write_bytesview(self.prefix3)
        }
        !self.hide3
      }
    }
    if visible {
      self.output.write_bytesview(line)
      self.output.write_byte(self.record_delimiter)
      if self.output.length() >= @stream.chunk_size {
        return Flush
      }
    }
  }
}

///|
fn CommMerge::should_warn(self : CommMerge, input : CommInput) -> Bool {
  !input.warned && input.descending && self.order_mode.active(self.unpairable)
}
