///|
// Strategy: join-record-output

///|
priv struct Input {
  records : @stream.RecordReader
  mut batch : @stream.RecordBatch?
  field : Int32
  name : String
  mut previous_key : BytesView?
  mut line_number : Int64
  mut warned : Bool
}

///|
fn Input::new(
  reader : &@io.BinaryReader,
  delimiter : Byte,
  field : Int32,
  name : String,
) -> Input {
  {
    records: @stream.RecordReader::from_binary(reader, delimiter~),
    batch: None,
    field,
    name,
    previous_key: None,
    line_number: 0,
    warned: false,
  }
}

///|
// Only a physical input read may block a producer. Flush completed output
// before that boundary, while consuming already buffered records directly.
async fn Input::read(self : Input, output : @stream.BlockWriter) -> BytesView? {
  for ;; {
    if self.batch is Some(batch) && batch.next() is Some(record) {
      return Some(record.data)
    }
    output.flush()
    self.batch = self.records.next_batch()
    if self.batch is None {
      return None
    }
  }
}

///|
async fn Input::next(
  self : Input,
  output : @stream.BlockWriter,
  separator : Byte?,
  check : @compare.OrderCheck,
  unpaired : Bool,
  ignore_case : Bool,
) -> JoinRow? {
  guard self.read(output) is Some(line) else { return None }
  let fields = split_fields(line, separator)
  let key = fields.get(self.field - 1).unwrap_or(b""[:])
  self.line_number += 1
  if !self.warned &&
    check.active(unpaired) &&
    self.previous_key is Some(previous) &&
    compare_bytes(previous, key, ignore_case) > 0 {
    output.flush()
    @stdio.stderr.text.write(
      "join: \{self.name}:\{self.line_number}: is not sorted: ",
    )
    let mut end = line.length()
    if end > 0 && line[end - 1] == b'\n' {
      end -= 1
    }
    for i in 0..<end {
      if line[i] == b'\x00' {
        end = i
        break
      }
    }
    @stdio.stderr.write(line[:end])
    @stdio.stderr.text.write("\n")
    if check is Always {
      raise JoinOrderError
    }
    self.warned = true
  }
  self.previous_key = Some(key)
  Some({ fields, key, })
}
