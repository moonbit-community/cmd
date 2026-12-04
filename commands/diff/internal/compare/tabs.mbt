///|
priv struct Column {
  size : Int64
  mut stops : Int32
  mut offset : Int64
}

///|
fn Column::advance(self : Column, cells : Int32) -> Unit {
  self.offset += cells.to_int64()
  if self.offset >= self.size {
    self.stops += (self.offset / self.size).to_int()
    self.offset %= self.size
  }
}

///|
fn Column::backspace(self : Column) -> Bool {
  if self.offset > 0 {
    self.offset -= 1
  } else if self.stops > 0 {
    self.stops -= 1
    self.offset = self.size - 1
  } else {
    return false
  }
  true
}

///|
// Canonicalize a horizontal run to one tab per crossed stop and the remaining
// spaces. The encoded run never exceeds the input length, even for wide tabs.
fn tab_comparison_key(value : BytesView, options : CompareOptions) -> Bytes {
  let (key, check_columns) = encode_tab_runs(value, options, comparing=false)
  // GNU diff hashes byte columns before checking printable columns. These
  // counts can differ for controls, or when a wide glyph straddles a stop.
  if check_columns {
    let out = @buffer.Buffer(capacity=key.length() + 5)
    out.write_byte(b'\x01')
    out.write_int_le(key.length())
    out.write_bytesview(key)
    out.write_bytesview(encode_tab_runs(value, options, comparing=true).0)
    return out.to_bytes()
  }
  key
}

///|
fn encode_tab_runs(
  value : BytesView,
  options : CompareOptions,
  comparing~ : Bool,
) -> (Bytes, Bool) {
  let mut check_columns = false
  let out = @buffer.Buffer(capacity=value.length())
  if !comparing {
    out.write_byte(b'\x00')
  }
  let col : Column = { size: options.tabsize, stops: 0, offset: 0L, }
  let mut i = 0
  while i < value.length() {
    let b = value[i]
    if b is (b' ' | b'\t') {
      let start = i
      let previous = col.stops
      while i < value.length() && value[i] is (b' ' | b'\t') {
        if value[i] == b'\t' {
          col.stops += 1
          col.offset = 0
        } else {
          col.advance(1)
        }
        i += 1
      }
      if previous == col.stops {
        out.write_bytesview(value[start:i])
      } else {
        for _ in previous..<col.stops {
          out.write_byte(b'\t')
        }
        for _ in 0..<col.offset.to_int() {
          out.write_byte(b' ')
        }
      }
      continue
    }
    let (ch, len) = options.profile.next(value, i)
    match b {
      b'\r' => {
        col.stops = 0
        col.offset = 0
      }
      b'\x08' => ignore(col.backspace())
      b'\x00' | b'\x07' | b'\x0b' | b'\x0c' => ()
      _ => {
        let width = if options.profile is CBytes {
          if b is (b' '..<=b'~') {
            1
          } else {
            check_columns = true
            if comparing {
              0
            } else {
              1
            }
          }
        } else {
          @textwidth.cells(ch, fallback=1)
        }
        let crosses = col.offset + width.to_int64() > col.size
        if crosses {
          check_columns = true
        }
        if comparing && crosses {
          col.stops += 1
          col.offset = 0
        } else {
          col.advance(width)
        }
      }
    }
    if options.ignore_case && b is (b'A'..<=b'Z') {
      out.write_byte((b.to_int() + 32).to_byte())
    } else {
      out.write_bytesview(value[i:i + len])
    }
    i += len
  }
  (out.to_bytes(), check_columns)
}

///|
fn PatchOutput::expanded(
  self : PatchOutput,
  value : BytesView,
  mark : String,
  options : CompareOptions,
) -> Unit {
  let col : Column = { size: options.tabsize, stops: 0, offset: 0L, }
  let mut i = 0
  let mut start = 0
  while i < value.length() {
    match value[i] {
      b'\t' => {
        self.bytes.write_bytesview(value[start:i])
        for remaining = col.size - col.offset
            remaining > 0
            remaining = remaining - 1 {
          self.bytes.write_byte(b' ')
        }
        col.stops += 1
        col.offset = 0
        i += 1
        start = i
      }
      b'\r' => {
        i += 1
        self.bytes.write_bytesview(value[start:i])
        if i < value.length() {
          self.write_string(mark)
        }
        start = i
        col.stops = 0
        col.offset = 0
      }
      b'\x08' => {
        if !col.backspace() {
          self.bytes.write_bytesview(value[start:i])
          start = i + 1
        }
        i += 1
      }
      _ => {
        let (ch, len) = options.profile.next(value, i)
        let width = if options.profile is CBytes {
          if value[i] >= b' ' && value[i] != b'\x7f' {
            1
          } else {
            0
          }
        } else {
          match ch {
            None => 1
            Some(_) => @textwidth.cells(ch, fallback=0)
          }
        }
        col.advance(width)
        i += len
      }
    }
  }
  self.bytes.write_bytesview(value[start:])
}
