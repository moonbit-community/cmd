///|
priv enum Style {
  All
  Nonempty
  Never
  Matching(@bytere.RecordMatcher)
}

///|
priv struct Numbering {
  mut style : Style
  markers : Array[(Bytes, Style)]
  width : Int32
  separator : String
  mut number : Int32
  starting_number : Int32
  increment : Int32
  number_format : String
  join_blank_lines : Int32
  no_renumber : Bool
  mut blank_run : Int32
  mut blank_prefix : Bytes?
}

///|
fn Numbering::new(
  header : Style,
  body : Style,
  footer : Style,
  delimiter : String,
  width~ : Int32,
  separator~ : String,
  starting_number~ : Int32,
  increment~ : Int32,
  number_format~ : String,
  join_blank_lines~ : Int32,
  no_renumber~ : Bool,
) -> Numbering {
  let markers = if delimiter.is_empty() {
    []
  } else {
    [
      (@utf8.encode(delimiter.repeat(3)), header),
      (@utf8.encode(delimiter.repeat(2)), body),
      (@utf8.encode(delimiter), footer),
    ]
  }
  {
    style: body,
    markers,
    width,
    separator,
    number: starting_number,
    starting_number,
    increment,
    number_format,
    join_blank_lines,
    no_renumber,
    blank_run: 0,
    blank_prefix: None,
  }
}

///|
fn Numbering::record(
  self : Numbering,
  data : BytesView,
) -> (FixedArray[Byte], Bool) {
  for (marker, style) in self.markers {
    if data.equal(marker[:]) {
      self.style = style
      self.blank_run = 0
      if !self.no_renumber {
        self.number = self.starting_number
      }
      return (FixedArray::make(1, b'\n'), false)
    }
  }
  let numbered = match self.style {
    All if data.is_empty() => {
      self.blank_run += 1
      if self.blank_run == self.join_blank_lines {
        self.blank_run = 0
        true
      } else {
        false
      }
    }
    All => {
      self.blank_run = 0
      true
    }
    Nonempty => !data.is_empty()
    Never => false
    Matching(pattern) => pattern.matches(data)
  }
  let prefix = if numbered {
    @utf8.encode(
      format_number(self.number, self.width, self.number_format) +
      self.separator,
    )
  } else {
    match self.blank_prefix {
      Some(prefix) => prefix
      None => {
        let prefix = @utf8.encode(
          " ".repeat(self.width + @utf8.encode(self.separator).length()),
        )
        self.blank_prefix = Some(prefix)
        prefix
      }
    }
  }
  let record = FixedArray::make(prefix.length() + data.length() + 1, b'\n')
  record.blit_from_bytesview(0, prefix[:])
  record.blit_from_bytesview(prefix.length(), data)
  (record, numbered)
}

///|
// A declined admission owns the complete record; its number advances only
// after the caller finishes the asynchronous write successfully.
fn Numbering::buffer_batch(
  self : Numbering,
  batch : @stream.RecordBatch,
  output : @stream.BlockWriter,
) -> (FixedArray[Byte], Bool)? raise {
  while batch.next() is Some(line) {
    let (record, numbered) = self.record(line.data)
    if !output.try_write_slice(record, 0, record.length()) {
      return Some((record, numbered))
    }
    if numbered {
      self.number += self.increment
    }
  }
  None
}
