///|
pub(all) enum Encoding {
  SevenBit
  EightBit
  Big16
  Little16
  Big32
  Little32
}

///|
pub fn Encoding::parse(value : String) -> Encoding? {
  match value {
    "s" => Some(SevenBit)
    "S" => Some(EightBit)
    "b" => Some(Big16)
    "l" => Some(Little16)
    "B" => Some(Big32)
    "L" => Some(Little32)
    _ => None
  }
}

///|
fn printable(byte : Byte, eight_bit : Bool, whitespace : Bool) -> Bool {
  byte == b'\t' ||
  (byte >= 0x20 && byte <= 0x7e) ||
  (eight_bit && byte >= 0x80) ||
  (whitespace && byte >= 10 && byte <= 13)
}

///|
priv struct Runs {
  writer : &@io.BinaryWriter
  pending : Array[Byte]
  separator : Bytes
  path : String
  prefix : Bool
  radix : Int32?
  minimum : Int64
  width : Int32
  mut emitting : Bool
}

///|
async fn Runs::append(self : Runs, bytes : BytesView, offset : Int64) -> Unit {
  if !self.emitting {
    if self.minimum - self.pending.length().to_int64() >
      bytes.length().to_int64() {
      for byte in bytes {
        self.pending.push(byte)
      }
      return
    }
    let start = offset -
      self.pending.length().to_int64() * self.width.to_int64()
    if self.prefix || self.radix is Some(_) {
      self.writer.write(
        @utf8.encode(record_prefix(self.path, start, self.prefix, self.radix)),
      )
    }
    if !self.pending.is_empty() {
      self.writer.write(Bytes::from_array(self.pending))
      self.pending.clear()
    }
    self.emitting = true
  }
  self.writer.write(bytes)
}

///|
async fn Runs::finish(self : Runs) -> Unit {
  if self.emitting {
    self.writer.write(self.separator)
    self.emitting = false
  }
  self.pending.clear()
}

///|
fn wide_character(
  data : BytesView,
  at : Int32,
  width : Int32,
  low : Int32,
  whitespace : Bool,
) -> Byte? {
  let byte = data[at + low]
  if !printable(byte, false, whitespace) {
    return None
  }
  for i in 0..<width {
    if i != low && data[at + i] != 0 {
      return None
    }
  }
  Some(byte)
}

///|
// Input errors terminate a run already written to the caller.
#warnings("-cancellable_defer")
pub async fn write_runs(
  reader : &@io.BinaryReader,
  writer : &@io.BinaryWriter,
  path : String,
  minimum : Int64,
  prefix : Bool,
  radix : Int32?,
  encoding : Encoding,
  whitespace~ : Bool = false,
  separator~ : String = "\n",
) -> Unit {
  let (width, low) = match encoding {
    SevenBit | EightBit => (1, 0)
    Big16 => (2, 1)
    Little16 => (2, 0)
    Big32 => (4, 3)
    Little32 => (4, 0)
  }
  let runs : Runs = {
    writer,
    pending: [],
    separator: @utf8.encode(separator),
    path,
    prefix,
    radix,
    minimum,
    width,
    emitting: false,
  }
  let chunks = @stream.ChunkReader::new(reader)
  let mut offset = 0L
  let mut carry = b""
  for ;; {
    let chunk = {
      errdefer runs.finish()
      chunks.read()
    }
    guard chunk is Some(chunk) else { break }
    let mut i = 0
    if width == 1 {
      let eight_bit = encoding is EightBit
      while i < chunk.length() {
        if printable(chunk[i], eight_bit, whitespace) {
          let start = i
          i += 1
          while i < chunk.length() && printable(chunk[i], eight_bit, whitespace) {
            i += 1
          }
          runs.append(chunk[start:i], offset + start.to_int64())
        } else {
          runs.finish()
          i += 1
        }
      }
    } else {
      let data = if carry.is_empty() { chunk } else { carry + chunk }
      while i <= data.length() - width {
        match wide_character(data, i, width, low, whitespace) {
          None => {
            runs.finish()
            // GNU resumes one byte past the first byte of a rejected code unit.
            i += 1
          }
          Some(first) => {
            let start = i
            let run = @buffer.Buffer()
            run.write_byte(first)
            i += width
            while i <= data.length() - width &&
                  wide_character(data, i, width, low, whitespace) is Some(byte) {
              run.write_byte(byte)
              i += width
            }
            runs.append(run.to_bytes(), offset + start.to_int64())
          }
        }
      }
      carry = data[i:].to_owned()
    }
    offset += i.to_int64()
  }
  runs.finish()
}
