///|
priv struct Hasher {
  update : (Bytes) -> Unit
  finish : (UInt64) -> Bytes
}

///|
fn fixed_hasher(algorithm : Algorithm) -> Hasher {
  match algorithm {
    Md5 => {
      let state = @crypto.MD5::new()
      {
        update: bytes => state.update(bytes),
        finish: _ => state.finalize().unsafe_reinterpret_as_bytes(),
      }
    }
    Sha1 => {
      let state = @mooncry.sha1_new()
      {
        update: bytes => @mooncry.sha1_update(state, bytes),
        finish: _ => @mooncry.sha1_finalize(state),
      }
    }
    Sha256 => {
      let state = @crypto.SHA256::new()
      {
        update: bytes => state.update(bytes),
        finish: _ => state.finalize().unsafe_reinterpret_as_bytes(),
      }
    }
    Sha512 => {
      let state = @crypto.SHA512::new()
      {
        update: bytes => state.update(bytes),
        finish: _ => state.finalize().unsafe_reinterpret_as_bytes(),
      }
    }
  }
}

///|
fn make_hasher(spec : DigestSpec) -> Hasher {
  match (spec.algorithm, spec.bits) {
    (Crc32b, _) => {
      let mut crc = 0U
      {
        update: bytes => crc = @crc32.update(crc, bytes[:]),
        finish: _ => integer_digest(crc, 4),
      }
    }
    (Fixed(algorithm), _) => fixed_hasher(algorithm)
    (Sha224, _) | (Sha2, 224) => {
      let state = @crypto.SHA224::new()
      {
        update: bytes => state.update(bytes),
        finish: _ => state.finalize().unsafe_reinterpret_as_bytes(),
      }
    }
    (Sha384, _) | (Sha2, 384) => {
      let state = @mooncry.sha384_new()
      {
        update: bytes => @mooncry.sha384_update(state, bytes),
        finish: _ => @mooncry.sha384_finalize(state),
      }
    }
    (Sha2, 256) => fixed_hasher(Sha256)
    (Sha2, _) => fixed_hasher(Sha512)
    (Sha3, _) => {
      let state = match spec.bits {
        224 => @mooncry.sha3_224_new()
        256 => @mooncry.sha3_256_new()
        384 => @mooncry.sha3_384_new()
        _ => @mooncry.sha3_512_new()
      }
      {
        update: bytes => @mooncry.sha3_update(state, bytes),
        finish: _ => @mooncry.sha3_finalize(state),
      }
    }
    (Blake2b, _) => {
      let state = Blake2bState::new(spec.bits / 8)
      {
        update: bytes => state.update(bytes[:]),
        finish: _ => state.finalize(),
      }
    }
    (Sm3, _) => {
      let state = @crypto.SM3::new()
      {
        update: bytes => state.update(bytes),
        finish: _ => state.finalize().unsafe_reinterpret_as_bytes(),
      }
    }
    (Bsd, _) => bsd_hasher()
    (Sysv, _) => sysv_hasher()
    (Crc, _) => posix_crc_hasher()
  }
}

///|
/// Hash the remaining bytes without closing the reader. Unsupported widths
/// raise Failure before the first read.
pub async fn digest_reader(
  spec : DigestSpec,
  reader : &@io.BinaryReader,
) -> (Bytes, UInt64) {
  guard spec.algorithm.supports_bits(spec.bits) else {
    raise Failure::Failure(
      "invalid digest length for \{spec.algorithm.label()}: \{spec.bits}",
    )
  }
  let hasher = make_hasher(spec)
  let mut length = 0UL
  let chunks = @stream.ChunkReader::new(reader)
  while chunks.read() is Some(chunk) {
    (hasher.update)(chunk)
    length += chunk.length().to_uint64()
  }
  let result = (hasher.finish)(length)
  let size = spec.bits / 8
  (
    if size == result.length() {
      result
    } else {
      result[:size].to_owned()
    },
    length,
  )
}
