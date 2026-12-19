///|
priv enum InputMode {
  Words
  Replacement
  Delimited(Int32)
}

///|
fn input_mode(delimiter : Int32?, grouping : Grouping) -> InputMode {
  match delimiter {
    Some(byte) => Delimited(if byte >= 128 { byte - 256 } else { byte })
    None => if grouping is Substitute(_) { Replacement } else { Words }
  }
}

///|
priv struct ItemReader {
  reader : @stream.ChunkReader
  mode : InputMode
  limit : Int32
  mut buffer : Bytes
  mut position : Int32
  mut ended : Bool
  mut warned_nul : Bool
}

///|
fn ItemReader::new(
  reader : &@io.BinaryReader,
  mode : InputMode,
  limit : Int32,
) -> ItemReader {
  {
    reader: @stream.ChunkReader::new(reader),
    mode,
    limit,
    buffer: b"",
    position: 0,
    ended: false,
    warned_nul: false,
  }
}

///|
async fn ItemReader::next(self : ItemReader) -> (BytesView, Bool)? {
  guard !self.ended else { return None }
  let bytes : Array[Byte] = []
  let mut quote : Byte? = None
  let mut escaped = false
  let mut started = false
  let mut previous_blank = false
  for ;; {
    if self.position == self.buffer.length() {
      match self.reader.read() {
        Some(chunk) => {
          self.buffer = chunk
          self.position = 0
        }
        None => {
          self.ended = true
          if quote is Some(delimiter) && !bytes.is_empty() {
            raise unmatched_quote(delimiter)
          }
          return if started && (!bytes.is_empty() || !escaped) {
            Some((Bytes::from_array(bytes), true))
          } else {
            None
          }
        }
      }
    }
    if self.mode is Delimited(delimiter) {
      let start = self.position
      let mut end = start
      // Preserve the signed-char delimiter boundary. Decode a completed view
      // before refilling; only items crossing chunks need an owned accumulator.
      while end < self.buffer.length() && self.buffer[end].to_int() != delimiter {
        end += 1
      }
      if end - start > self.limit - bytes.length() {
        raise XargsError("input item exceeds \{self.limit} byte limit")
      }
      self.position = end
      if end < self.buffer.length() && bytes.is_empty() {
        self.position += 1
        return Some((self.buffer[start:end], true))
      }
      for byte in self.buffer[start:end] {
        bytes.push(byte)
      }
      if end < self.buffer.length() {
        self.position += 1
        return Some((Bytes::from_array(bytes), true))
      }
      started = started || end > start
      continue
    }
    while self.position < self.buffer.length() {
      let byte = self.buffer[self.position]
      self.position += 1
      let continued = previous_blank
      previous_blank = byte is (b' ' | b'\t')
      if !self.warned_nul && byte == b'\x00' {
        self.warned_nul = true
        @stdio.stderr.text.write(
          "xargs: WARNING: a NUL character occurred in the input.  It cannot be passed through in the argument list.  Did you mean to use the --null option?\n",
        )
      }
      if escaped {
        bytes.push(byte)
        escaped = false
      } else if quote is Some(delimiter) {
        if byte == b'\n' {
          raise unmatched_quote(delimiter)
        }
        if byte == delimiter {
          quote = None
        } else {
          bytes.push(byte)
        }
      } else if !started &&
        byte is (b' ' | b'\t' | b'\n' | b'\r' | b'\x0b' | b'\x0c') {
        continue
      } else if byte == b'\n' || (!(self.mode is Replacement) && previous_blank) {
        return Some((Bytes::from_array(bytes), byte == b'\n' && !continued))
      } else {
        started = true
        match byte {
          b'\\' => escaped = true
          b'\'' | b'"' => quote = Some(byte)
          other => bytes.push(other)
        }
      }
      if bytes.length() > self.limit {
        raise XargsError("input item exceeds \{self.limit} byte limit")
      }
    }
  }
}

///|
fn unmatched_quote(quote : Byte) -> XargsError {
  let name = if quote == b'\'' { "single" } else { "double" }
  XargsError(
    "unmatched \{name} quote; by default quotes are special to xargs unless you use the -0 option",
  )
}
