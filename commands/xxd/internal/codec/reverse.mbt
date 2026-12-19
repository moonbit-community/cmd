///|
priv enum Phase {
  Leading
  Address
  Data
  SkipLine
}

///|
struct Decoder {
  style : Style
  cols : Int32
  base : Int64
  mut want : Int64
  mut column : Int32
  mut phase : Phase
  mut first : Int32
  mut second : Int32
  mut bits : Int32
  mut bit_count : Int32
}

///|
pub fn Decoder::new(style : Style, cols : Int32, base : Int64) -> Decoder {
  {
    style,
    cols,
    base,
    want: 0L,
    column: 0,
    phase: Leading,
    first: -1,
    second: 0,
    bits: 0,
    bit_count: 0,
  }
}

///|
fn Decoder::newline(self : Decoder) -> Unit {
  if !(self.style is Plain) {
    self.want = 0L
  }
  self.column = 0
  self.bits = 0
  self.bit_count = 0
  self.phase = Leading
}

///|
pub fn Decoder::feed(
  self : Decoder,
  byte : Byte,
) -> (Int64, Byte?)? raise DecodeError {
  if byte == b'\r' {
    return None
  }
  if self.phase is SkipLine {
    if byte == b'\n' {
      self.newline()
    }
    return None
  }
  if self.style is Plain && byte is (b' ' | b'\n' | b'\t') {
    return None
  }
  let third = self.second
  if !(self.style is Bits) {
    self.second = self.first
  }
  self.first = hex_val(byte)
  if self.phase is Leading {
    if self.first < 0 {
      return None
    }
    self.phase = if self.style is Plain { Data } else { Address }
  }
  if self.phase is Address {
    if self.first < 0 {
      self.phase = Data
    } else {
      if self.want > (9223372036854775807L - self.first.to_int64()) / 16L {
        raise DecodeError("xxd: addressed offset overflow.")
      }
      self.want = self.want * 16L + self.first.to_int64()
    }
    return None
  }
  let target = checked_offset(self.base, self.want)
  let mut result : Byte? = None
  if self.style is Bits {
    if byte is (b'0' | b'1') {
      self.bits = (self.bits << 1) | (byte.to_int() - 0x30)
      self.bit_count += 1
    }
    if self.bit_count == 8 {
      result = Some(self.bits.to_byte())
      self.bits = 0
      self.bit_count = 0
    }
  } else if self.second >= 0 && self.first >= 0 {
    result = Some(((self.second << 4) | self.first).to_byte())
    self.first = -1
  } else if self.first < 0 && self.second < 0 && third < 0 {
    self.phase = SkipLine
  }
  if result is Some(_) {
    self.want = checked_offset(self.want, 1L)
    if !(self.style is Plain) {
      self.column += 1
      if self.column >= self.cols {
        self.phase = SkipLine
      }
    }
  }
  if byte == b'\n' {
    self.newline()
  }
  Some((target, result))
}
