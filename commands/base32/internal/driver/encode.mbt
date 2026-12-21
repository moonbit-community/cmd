///|
// Strategy: base32-byte-encoding
priv struct Base32Encoder {
  wrap : @basenc.Wrap
  pending : FixedArray[Byte]
  mut count : Int32
}

///|
fn Base32Encoder::new(wrap : Int32) -> Base32Encoder {
  {
    wrap: @basenc.Wrap::new(wrap),
    pending: FixedArray::make(5, b'\x00'),
    count: 0,
  }
}

///|
fn encode_groups(
  input : BytesView,
  output : FixedArray[Byte],
  destination : Int32,
) -> Unit {
  let alphabet = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
  let mut target = destination
  for index = 0; index + 4 < input.length(); index = index + 5 {
    let a = input[index].to_int()
    let b = input[index + 1].to_int()
    let c = input[index + 2].to_int()
    let d = input[index + 3].to_int()
    let e = input[index + 4].to_int()
    output[target] = alphabet[a >> 3]
    output[target + 1] = alphabet[((a << 2) | (b >> 6)) & 31]
    output[target + 2] = alphabet[(b >> 1) & 31]
    output[target + 3] = alphabet[((b << 4) | (c >> 4)) & 31]
    output[target + 4] = alphabet[((c << 1) | (d >> 7)) & 31]
    output[target + 5] = alphabet[(d >> 2) & 31]
    output[target + 6] = alphabet[((d << 3) | (e >> 5)) & 31]
    output[target + 7] = alphabet[e & 31]
    target += 8
  }
}

///|
// The reader bounds each call. Only the unfinished quantum survives it.
fn Base32Encoder::encode(self : Base32Encoder, input : BytesView) -> Bytes {
  let output = FixedArray::make((input.length() + self.count) / 5 * 8, b'=')
  let mut index = 0
  let mut target = 0
  if self.count != 0 {
    while self.count < 5 && index < input.length() {
      self.pending[self.count] = input[index]
      self.count += 1
      index += 1
    }
    if self.count == 5 {
      encode_groups(self.pending.unsafe_reinterpret_as_bytes()[:], output, 0)
      self.count = 0
      target = 8
    }
  }
  let complete = (input.length() - index) / 5 * 5
  encode_groups(input[index:index + complete], output, target)
  index += complete
  while index < input.length() {
    self.pending[self.count] = input[index]
    self.count += 1
    index += 1
  }
  self.wrap.apply(output.unsafe_reinterpret_as_bytes())
}

///|
fn Base32Encoder::finish(self : Base32Encoder) -> Bytes {
  let output = FixedArray::make(if self.count == 0 { 0 } else { 8 }, b'=')
  if self.count != 0 {
    for index in self.count..<5 {
      self.pending[index] = b'\x00'
    }
    encode_groups(self.pending.unsafe_reinterpret_as_bytes()[:], output, 0)
    let symbols = (self.count * 8 + 4) / 5
    for index in symbols..<8 {
      output[index] = b'='
    }
  }
  self.count = 0
  self.wrap.apply(output.unsafe_reinterpret_as_bytes(), ending=true)
}

///|
async fn encode_stream(
  reader : &@io.BinaryReader,
  wrap : Int32,
  writer : &@io.BinaryWriter,
) -> Unit {
  let encoder = Base32Encoder::new(wrap)
  let chunks = @stream.ChunkReader::new(reader)
  while chunks.read() is Some(chunk) {
    let output = encoder.encode(chunk)
    if !output.is_empty() {
      writer.write(output)
    }
  }
  let output = encoder.finish()
  if !output.is_empty() {
    writer.write(output)
  }
}
