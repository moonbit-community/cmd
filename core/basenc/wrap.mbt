///|
struct Wrap {
  width : Int32
  mut column : Int32
}

///|
pub fn Wrap::new(width : Int32) -> Wrap {
  { width: width.max(0), column: 0, }
}

///|
pub fn Wrap::apply(self : Wrap, raw : Bytes, ending~ : Bool = false) -> Bytes {
  if self.width == 0 {
    return raw
  }
  if !ending && raw.length() < self.width - self.column {
    self.column += raw.length()
    return raw
  }
  let total = self.column.to_int64() + raw.length().to_int64()
  let breaks = total / self.width.to_int64()
  let tail = if ending && total % self.width.to_int64() != 0 { 1 } else { 0 }
  let output = FixedArray::make(raw.length() + breaks.to_int() + tail, b'\n')
  let mut source = 0
  let mut destination = 0
  while source < raw.length() {
    let count = (self.width - self.column).min(raw.length() - source)
    output.blit_from_bytes(destination, raw, source, count)
    source += count
    destination += count
    self.column += count
    if self.column == self.width {
      self.column = 0
      destination += 1
    }
  }
  if ending {
    self.column = 0
  }
  output.unsafe_reinterpret_as_bytes()
}
