///|
pub(all) enum Encoding {
  SevenBit
  EightBit
  Big16
  Little16
  Big32
  Little32
  Unicode(UnicodeDisplay)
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
fn record_prefix(
  path : String,
  offset : Int64,
  prefix : Bool,
  radix : Int32?,
) -> String {
  let mut line = ""
  if prefix {
    line += (if path == "-" { "{standard input}" } else { path }) + ": "
  }
  match radix {
    Some(base) => {
      let address = offset.to_string(radix=base)
      line += " ".repeat((7 - address.length()).max(0)) + address + " "
    }
    None => ()
  }
  line
}

///|
priv enum Run {
  Idle
  Candidate(start~ : Int64, count~ : Int64)
  Emitting
}

///|
priv struct Runs {
  writer : &@io.BinaryWriter
  pending : @buffer.Buffer
  separator : Bytes
  path : String
  prefix : Bool
  radix : Int32?
  minimum : Int64
  mut state : Run
}

///|
async fn Runs::append(
  self : Runs,
  bytes : BytesView,
  characters : Int32,
  offset : Int64,
) -> Unit {
  let (start, count) = match self.state {
    Emitting => return self.writer.write(bytes)
    Candidate(start~, count=previous) =>
      (start, previous + characters.to_int64())
    Idle => (offset, characters.to_int64())
  }
  if count < self.minimum {
    self.pending.write_bytesview(bytes)
    self.state = Candidate(start~, count~)
    return
  }
  if self.prefix || self.radix is Some(_) {
    self.writer.write(
      @utf8.encode(record_prefix(self.path, start, self.prefix, self.radix)),
    )
  }
  if self.state is Candidate(..) {
    @stream.flush_binary(self.writer, self.pending)
  }
  self.state = Emitting
  self.writer.write(bytes)
}

///|
async fn Runs::finish(self : Runs) -> Unit {
  match self.state {
    Idle => return
    Candidate(..) => self.pending.reset()
    Emitting => self.writer.write(self.separator)
  }
  self.state = Idle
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
  section? : (Int64, Int64),
) -> Unit {
  let runs : Runs = {
    writer,
    pending: @buffer.Buffer(),
    separator: @utf8.encode(separator),
    path,
    prefix,
    radix,
    minimum,
    state: Idle,
  }
  let read_chunk : async () -> Bytes? = match section {
    Some((_, length)) => {
      let mut remaining = length
      () => {
        guard remaining > 0 else { return None }
        let size = remaining.min(@stream.chunk_size.to_int64()).to_int()
        let bytes = reader.read_exactly(size)
        remaining -= size.to_int64()
        Some(bytes)
      }
    }
    None => {
      let chunks = @stream.ChunkReader::new(reader)
      () => chunks.read()
    }
  }
  let base = section.map(pair => pair.0)
  let (width, low) = match encoding {
    SevenBit | EightBit => (1, 0)
    Big16 => (2, 1)
    Little16 => (2, 0)
    Big32 => (4, 3)
    Little32 => (4, 0)
    Unicode(display) =>
      return write_unicode(read_chunk, runs, display, whitespace, base)
  }
  let mut offset = base.unwrap_or(0L)
  let mut carry = b""
  for ;; {
    let chunk = {
      errdefer runs.finish()
      read_chunk()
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
          runs.append(chunk[start:i], i - start, offset + start.to_int64())
        } else {
          if !(runs.state is Idle) {
            runs.finish()
          }
          i += 1
          while i < chunk.length() &&
                !printable(chunk[i], eight_bit, whitespace) {
            i += 1
          }
        }
      }
    } else {
      let data = if carry.is_empty() { chunk } else { carry + chunk }
      while i <= data.length() - width {
        match wide_character(data, i, width, low, whitespace) {
          None => {
            if !(runs.state is Idle) {
              runs.finish()
            }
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
            runs.append(run.to_bytes(), run.length(), offset + start.to_int64())
          }
        }
      }
      carry = data[i:].to_owned()
    }
    offset += i.to_int64()
  }
  runs.finish()
}
