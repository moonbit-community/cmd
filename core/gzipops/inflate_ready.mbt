///|
// Strategy: inflate-ready-spans

///|
priv enum ReadyStep {
  NeedInput
  NeedOutput
  MatchTail(Int32, Int32)
  EndBlock
}

///|
// A token needs at most 15 + 5 + 15 + 13 bits. With six bytes reserved,
// filling in pairs never crosses the buffer end, even for the last field.
// At most 14 bits remain before a fill, so the pair fits in the 32-bit cursor.
fn Bits::ensure_ready(self : Bits, count : Int32) -> Unit {
  if self.available < count {
    let pair = self.buffer[self.position].to_uint() |
      (self.buffer[self.position + 1].to_uint() << 8)
    self.pending = self.pending | (pair << self.available)
    self.position += 2
    self.available += 16
  }
}

///|
fn Bits::take_ready(self : Bits, count : Int32) -> Int32 {
  self.ensure_ready(count)
  let value = self.peek(count)
  self.drop_bits(count)
  value
}

///|
fn Huffman::read_ready(self : Huffman, bits : Bits) -> Int32 raise {
  bits.ensure_ready(15)
  self.buffered(bits).unwrap()
}

///|
fn compressed_ready(
  bits : Bits,
  literal : Huffman,
  distance : Huffman,
  output : Inflater,
) -> ReadyStep raise {
  for ;; {
    if output.count == output.pending.length() {
      return NeedOutput
    }
    if bits.end - bits.position < 6 {
      return NeedInput
    }
    let symbol = literal.read_ready(bits)
    if symbol < 256 {
      output.push(symbol.to_byte())
    } else if symbol == 256 {
      return EndBlock
    } else {
      guard symbol <= 285 else { raise GzipError("invalid length symbol") }
      let length = length_base[symbol - 257] +
        bits.take_ready(length_extra[symbol - 257])
      let distance_symbol = distance.read_ready(bits)
      guard distance_symbol < 30 else {
        raise GzipError("invalid distance symbol")
      }
      let offset = distance_base[distance_symbol] +
        bits.take_ready(distance_extra[distance_symbol])
      let tail = output.copy_match(offset, length)
      if tail > 0 {
        // Commit the already decoded token once. The caller flushes before
        // copying its tail from the same overlapping history after wraparound.
        return MatchTail(offset, tail)
      }
    }
  }
}
