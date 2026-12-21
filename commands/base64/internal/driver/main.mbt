///|
fn sextet(c : Byte) -> Int32 raise @basenc.DecodeError {
  match c {
    b'A'..<=b'Z' => c.to_int() - 0x41
    b'a'..<=b'z' => c.to_int() - 0x61 + 26
    b'0'..<=b'9' => c.to_int() - 0x30 + 52
    b'+' => 62
    b'/' => 63
    _ => raise @basenc.DecodeError("base64: invalid input")
  }
}

///|
fn decode_quad(
  quad : ArrayView[Byte],
  out : Array[Byte],
) -> Unit raise @basenc.DecodeError {
  guard quad.length() >= 2 else {
    raise @basenc.DecodeError("base64: invalid input")
  }
  let c0 = quad[0]
  let c1 = quad[1]
  let v0 = sextet(c0)
  let v1 = sextet(c1)
  // Commit each determined byte before validating later symbols or padding.
  out.push(((v0 << 2) | (v1 >> 4)).to_byte())
  guard quad.length() >= 3 else {
    raise @basenc.DecodeError("base64: invalid input")
  }
  let c2 = quad[2]
  if c2 == b'=' {
    guard quad.length() == 4 && quad[3] == b'=' && (v1 & 15) == 0 else {
      raise @basenc.DecodeError("base64: invalid input")
    }
    return
  }
  let v2 = sextet(c2)
  out.push(((v1 << 4) | (v2 >> 2)).to_byte())
  guard quad.length() == 4 else {
    raise @basenc.DecodeError("base64: invalid input")
  }
  let c3 = quad[3]
  if c3 == b'=' {
    guard (v2 & 3) == 0 else {
      raise @basenc.DecodeError("base64: invalid input")
    }
  } else {
    out.push(((v2 << 6) | sextet(c3)).to_byte())
  }
}

///|
#warnings("-cancellable_defer")
async fn decode_stream(
  reader : &@io.BinaryReader,
  ignore_garbage : Bool,
  writer~ : &@io.BinaryWriter = @stdio.stdout,
) -> Unit {
  let quad : Array[Byte] = []
  let chunks = @stream.ChunkReader::new(reader)
  let out : Array[Byte] = []
  for ;; {
    let chunk = chunks.read()
    {
      errdefer (if !out.is_empty() { writer.write(Bytes::from_array(out)) })
      match chunk {
        Some(bytes) =>
          for byte in bytes {
            if byte == b'\n' ||
              (
                ignore_garbage &&
                !(byte
                is (b'A'..<=b'Z'
                | b'a'..<=b'z'
                | b'0'..<=b'9'
                | b'+'
                | b'/'
                | b'='))
              ) {
              continue
            }
            quad.push(byte)
            if quad.length() == 4 {
              decode_quad(quad, out)
              quad.clear()
            }
          }
        None if !quad.is_empty() => {
          // Incomplete explicit padding must fail after the determined bytes.
          if !quad.contains(b'=') && quad.length() >= 2 {
            while quad.length() < 4 {
              quad.push(b'=')
            }
          }
          decode_quad(quad, out)
        }
        None => break
      }
    }
    if !out.is_empty() {
      writer.write(Bytes::from_array(out))
      out.clear()
    }
    if chunk is None {
      break
    }
  }
}

///|
pub async fn run_main() -> Unit {
  let status = @basenc.run(
    "base64",
    @env.args()[1:],
    option_specs(),
    version=MODULE_VERSION,
    help=metadata_help(),
    default_wrap=DEFAULT_WRAP,
    (reader, mode) => {
      match mode {
        Encode(wrap) => encode_stream(reader, wrap)
        Decode(ignore_garbage~) => decode_stream(reader, ignore_garbage)
      }
    },
  )
  if status != 0 {
    @env.exit(status)
  }
}
