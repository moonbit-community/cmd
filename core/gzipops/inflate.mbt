///|
priv enum DecodeEntry {
  Invalid
  Symbol(Int32, Int32)
  More(FixedArray[DecodeEntry], Int32)
}

///|
priv struct Huffman {
  main_bits : Int32
  main : FixedArray[DecodeEntry]
}

///|
fn huffman(
  lengths : ArrayView[Int32],
  strict~ : Bool = false,
  main_bits~ : Int32 = 9,
) -> Huffman raise {
  let counts = Array::make(16, 0)
  let mut width = 0
  for length in lengths {
    guard length >= 0 && length <= 15 else {
      raise GzipError("invalid Huffman code length")
    }
    if length > 0 {
      counts[length] += 1
      if length > width {
        width = length
      }
    }
  }
  let next = Array::make(16, 0)
  let mut space = 1
  let mut code = 0
  for length in 1..<=15 {
    space = space * 2 - counts[length]
    guard space >= 0 else { raise GzipError("oversubscribed Huffman tree") }
    code = (code + counts[length - 1]) << 1
    next[length] = code
  }
  if space > 0 && (strict || (width != 0 && width != 1)) {
    raise GzipError("incomplete Huffman tree")
  }
  // An empty distance alphabet has one invalid entry requiring zero bits.
  let main_bits = main_bits.min(width)
  let main = FixedArray::make(1 << main_bits, DecodeEntry::Invalid)
  let sub_widths = FixedArray::make(1 << main_bits, 0)
  let reversed_codes = Array::make(lengths.length(), 0)
  for symbol, length in lengths {
    if length == 0 {
      continue
    }
    let mut reversed = 0
    let mut value = next[length]
    for _ in 0..<length {
      reversed = (reversed << 1) | (value & 1)
      value = value >> 1
    }
    next[length] += 1
    reversed_codes[symbol] = reversed
    if length > main_bits {
      let prefix = reversed & ((1 << main_bits) - 1)
      sub_widths[prefix] = sub_widths[prefix].max(length - main_bits)
    }
  }
  for prefix, sub_width in sub_widths {
    if sub_width > 0 {
      main[prefix] = More(FixedArray::make(1 << sub_width, Invalid), sub_width)
    }
  }
  for symbol, length in lengths {
    if length == 0 {
      continue
    }
    let reversed = reversed_codes[symbol]
    let entry = Symbol(symbol, length)
    if length <= main_bits {
      for index = reversed; index < main.length(); index = index + (1 << length) {
        main[index] = entry
      }
    } else {
      let prefix = reversed & ((1 << main_bits) - 1)
      guard main[prefix] is More(table, _) else { abort("missing subtable") }
      for index = reversed >> main_bits
          index < table.length()
          index = index + (1 << (length - main_bits)) {
        table[index] = entry
      }
    }
  }
  { main_bits, main, }
}

///|
// A short code may be complete before the full lookup width is available.
// Check that case before reading another byte, preserving late read errors.
fn Huffman::buffered(self : Huffman, bits : Bits) -> Int32? raise {
  match self.main[bits.peek(self.main_bits)] {
    Symbol(symbol, length) if length <= bits.available => {
      bits.drop_bits(length)
      Some(symbol)
    }
    More(table, width) if bits.available >= self.main_bits =>
      match table[bits.peek(self.main_bits + width) >> self.main_bits] {
        Symbol(symbol, length) if length <= bits.available => {
          bits.drop_bits(length)
          Some(symbol)
        }
        Invalid if bits.available >= self.main_bits + width =>
          raise GzipError("invalid Huffman code")
        _ => None
      }
    Invalid if bits.available >= self.main_bits =>
      raise GzipError("invalid Huffman code")
    _ => None
  }
}

///|
async fn Huffman::read(self : Huffman, bits : Bits) -> Int32 {
  for ;; {
    if self.buffered(bits) is Some(symbol) {
      return symbol
    }
    guard bits.fill_byte() else { raise GzipError("unexpected end of file") }
  }
}

///|
fn fixed_trees() -> (Huffman, Huffman) raise {
  let lengths = Array::makei(288, symbol => {
    if symbol <= 143 {
      8
    } else if symbol <= 255 {
      9
    } else if symbol <= 279 {
      7
    } else {
      8
    }
  })
  (huffman(lengths[:]), huffman(Array::make(32, 5)[:], main_bits=6))
}

///|
async fn dynamic_trees(bits : Bits) -> (Huffman, Huffman) {
  let literal_count = bits.take(5) + 257
  let distance_count = bits.take(5) + 1
  let code_count = bits.take(4) + 4
  guard literal_count <= 286 else {
    raise GzipError("invalid literal code count")
  }
  let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
  let code_lengths = Array::make(19, 0)
  for index in 0..<code_count {
    code_lengths[order[index]] = bits.take(3)
  }
  let tree = huffman(code_lengths[:], strict=true, main_bits=7)
  let total = literal_count + distance_count
  let lengths : Array[Int32] = Array(capacity=total)
  while lengths.length() < total {
    let symbol = tree.read(bits)
    let (value, count) = match symbol {
      0..<=15 => (symbol, 1)
      16 => {
        guard !lengths.is_empty() else {
          raise GzipError("missing previous code length")
        }
        (lengths[lengths.length() - 1], bits.take(2) + 3)
      }
      17 => (0, bits.take(3) + 3)
      18 => (0, bits.take(7) + 11)
      _ => raise GzipError("invalid code-length symbol")
    }
    guard count <= total - lengths.length() else {
      raise GzipError("code-length repeat exceeds tree")
    }
    for _ in 0..<count {
      lengths.push(value)
    }
  }
  guard lengths[256] > 0 else { raise GzipError("missing end-of-block code") }
  (
    huffman(lengths[:literal_count]),
    huffman(lengths[literal_count:], main_bits=6),
  )
}

///|
priv struct Inflater {
  mut fixed_cache : (Huffman, Huffman)?
  mut crc : UInt32
  mut size : Int64
  pending : FixedArray[Byte]
  mut count : Int32
  writer : &@io.BinaryWriter
  test_only : Bool
}

///|
fn Inflater::new(writer : &@io.BinaryWriter, test_only : Bool) -> Inflater {
  {
    fixed_cache: None,
    crc: 0U,
    size: 0L,
    pending: FixedArray::make(BUFFER_SIZE, b'\x00'),
    count: 0,
    writer,
    test_only,
  }
}

///|
fn Inflater::push(self : Inflater, byte : Byte) -> Unit {
  // Flushed bytes remain in the buffer as history until their slots are reused.
  self.pending[self.count] = byte
  self.count += 1
}

///|
fn Inflater::append(
  self : Inflater,
  bytes : FixedArray[Byte],
  offset : Int32,
  length : Int32,
) -> Unit {
  bytes.blit_to(
    self.pending,
    src_offset=offset,
    dst_offset=self.count,
    len=length,
  )
  self.count += length
}

///|
fn Inflater::copy_match(
  self : Inflater,
  distance : Int32,
  length : Int32,
) -> Int32 raise GzipError {
  // A full flush already establishes all 32 KiB of addressable history.
  guard distance <= self.count || self.size > 0L else {
    raise GzipError("distance exceeds output history")
  }
  let copied = length.min(self.pending.length() - self.count)
  // Overlapping matches read bytes produced earlier in this same forward copy.
  let start = self.count
  for index in start..<(start + copied) {
    let byte = self.pending[(index - distance) & (BUFFER_SIZE - 1)]
    self.pending[index] = byte
  }
  self.count += copied
  length - copied
}

///|
async fn Inflater::flush(self : Inflater) -> Unit {
  if self.count > 0 {
    let bytes = self.pending.unsafe_reinterpret_as_bytes()[:self.count]
    self.crc = @crc32.update(self.crc, bytes)
    self.size += self.count.to_int64()
    self.count = 0
    if !self.test_only {
      self.writer.write(bytes)
    }
  }
}

///|
async fn stored_payload(bits : Bits, length : Int32, output : Inflater) -> Unit {
  let mut remaining = length
  // LEN and NLEN consume the last buffered bits after byte alignment.
  while remaining > 0 {
    guard bits.refill() else { raise GzipError("unexpected end of file") }
    let count = remaining
      .min(bits.end - bits.position)
      .min(output.pending.length() - output.count)
    output.append(bits.buffer, bits.position, count)
    bits.position += count
    remaining -= count
    if output.count == output.pending.length() {
      output.flush()
    }
  }
}

///|
let length_base : ReadOnlyArray[Int32] = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83,
  99, 115, 131, 163, 195, 227, 258,
]

///|
let length_extra : ReadOnlyArray[Int32] = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5,
  5, 0,
]

///|
let distance_base : ReadOnlyArray[Int32] = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
  1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
]

///|
let distance_extra : ReadOnlyArray[Int32] = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11,
  12, 12, 13, 13,
]

///|
async fn compressed_block(
  bits : Bits,
  literal : Huffman,
  distance : Huffman,
  output : Inflater,
) -> Unit {
  for ;; {
    match compressed_ready(bits, literal, distance, output) {
      EndBlock => return
      NeedOutput => {
        output.flush()
        continue
      }
      MatchTail(offset, length) => {
        output.flush()
        ignore(output.copy_match(offset, length))
        continue
      }
      NeedInput => ()
    }
    let symbol = literal.read(bits)
    if symbol < 256 {
      output.push(symbol.to_byte())
    } else if symbol == 256 {
      return
    } else {
      guard symbol <= 285 else { raise GzipError("invalid length symbol") }
      let length = length_base[symbol - 257] +
        bits.take(length_extra[symbol - 257])
      let distance_symbol = distance.read(bits)
      guard distance_symbol < 30 else {
        raise GzipError("invalid distance symbol")
      }
      let offset = distance_base[distance_symbol] +
        bits.take(distance_extra[distance_symbol])
      let tail = output.copy_match(offset, length)
      if tail > 0 {
        output.flush()
        ignore(output.copy_match(offset, tail))
      }
    }
  }
}

///|
// Deferred output remains cancellable if the downstream writer stalls.
#warnings("-cancellable_defer")
async fn Inflater::inflate_member(
  self : Inflater,
  bits : Bits,
) -> (UInt32, Int64) {
  self.crc = 0U
  self.size = 0L
  errdefer self.flush()
  for ;; {
    let is_last = bits.take(1) != 0
    match bits.take(2) {
      0 => {
        bits.align()
        let length = bits.take(16)
        guard (length ^ bits.take(16)) == 0xffff else {
          raise GzipError("invalid stored-block length")
        }
        stored_payload(bits, length, self)
      }
      1 => {
        let (literal, distance) = match self.fixed_cache {
          Some(trees) => trees
          None => {
            let trees = fixed_trees()
            self.fixed_cache = Some(trees)
            trees
          }
        }
        compressed_block(bits, literal, distance, self)
      }
      2 => {
        let (literal, distance) = dynamic_trees(bits)
        compressed_block(bits, literal, distance, self)
      }
      _ => raise GzipError("reserved deflate block type")
    }
    if is_last {
      break
    }
  }
  bits.align()
  self.flush()
  (self.crc, self.size)
}
