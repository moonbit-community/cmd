///|
fn base32_value(c : Byte) -> Int32 raise @basenc.DecodeError {
  match c {
    b'A'..<=b'Z' => c.to_int() - 0x41
    b'2'..<=b'7' => c.to_int() - 0x32 + 26
    _ => raise @basenc.DecodeError("base32: invalid input")
  }
}

///|
fn decode_block(
  block : Array[Byte],
  out : Array[Byte],
) -> Unit raise @basenc.DecodeError {
  if block.length() != 8 {
    raise @basenc.DecodeError("base32: invalid input")
  }
  let c0 = base32_value(block[0])
  let c1 = base32_value(block[1])
  // GNU emits each byte as soon as its required symbols are checked.
  out.push(((c0 << 3) | (c1 >> 2)).to_byte())
  if block[2] == b'=' {
    if (c1 & 3) != 0 || !block[3:].iter().all(byte => byte == b'=') {
      raise @basenc.DecodeError("base32: invalid input")
    }
    return
  }
  let c2 = base32_value(block[2])
  let c3 = base32_value(block[3])
  out.push(((c1 << 6) | (c2 << 1) | (c3 >> 4)).to_byte())
  if block[4] == b'=' {
    if (c3 & 15) != 0 || !block[5:].iter().all(byte => byte == b'=') {
      raise @basenc.DecodeError("base32: invalid input")
    }
    return
  }
  let c4 = base32_value(block[4])
  out.push(((c3 << 4) | (c4 >> 1)).to_byte())
  if block[5] == b'=' {
    if (c4 & 1) != 0 || block[6] != b'=' || block[7] != b'=' {
      raise @basenc.DecodeError("base32: invalid input")
    }
    return
  }
  let c5 = base32_value(block[5])
  let c6 = base32_value(block[6])
  out.push(((c4 << 7) | (c5 << 2) | (c6 >> 3)).to_byte())
  if block[7] == b'=' {
    guard (c6 & 7) == 0 else {
      raise @basenc.DecodeError("base32: invalid input")
    }
  } else {
    let c7 = base32_value(block[7])
    out.push(((c6 << 5) | c7).to_byte())
  }
}

///|
async fn write_decoded(
  writer : &@io.BinaryWriter,
  out : Array[Byte],
) -> Unit raise @basenc.DecodeError {
  if !out.is_empty() {
    writer.write(Bytes::from_array(out)) catch {
      err =>
        raise @basenc.DecodeError(
          "base32: write failed: \{@stream.transport_cause(err)}",
        )
    }
    out.clear()
  }
}

///|
// The complete read must succeed before the first output. Batch only
// the decoded bytes and never retry a writer that accepted a prefix.
#warnings("-cancellable_defer")
async fn decode_stream(
  reader : &@io.BinaryReader,
  ignore_garbage : Bool,
  writer : &@io.BinaryWriter,
) -> Unit {
  let input = reader.read_all()
  let block : Array[Byte] = []
  let out : Array[Byte] = []
  for start = 0; start < input.length(); {
    let end = start + @stream.chunk_size.min(input.length() - start)
    {
      errdefer write_decoded(writer, out)
      for byte in input[start:end] {
        if byte == b'\n' ||
          (ignore_garbage && !(byte is (b'A'..<=b'Z' | b'2'..<=b'7' | b'='))) {
          continue
        }
        block.push(byte)
        if block.length() == 8 {
          decode_block(block, out)
          block.clear()
        }
      }
      if end == input.length() && !block.is_empty() {
        if !block.contains(b'=') {
          while block.length() < 8 {
            block.push(b'=')
          }
        }
        decode_block(block, out)
      }
    }
    write_decoded(writer, out)
    continue end
  }
}

///|
pub async fn run_main() -> Unit {
  let status = @basenc.run(
    "base32",
    @env.args()[1:],
    option_specs(),
    version=MODULE_VERSION,
    help=metadata_help(),
    default_wrap=DEFAULT_WRAP,
    (reader, mode) => {
      match mode {
        Encode(wrap) => encode_stream(reader, wrap, @stdio.stdout)
        Decode(ignore_garbage~) =>
          decode_stream(reader, ignore_garbage, @stdio.stdout)
      }
    },
  )
  if status != 0 {
    @env.exit(status)
  }
}
