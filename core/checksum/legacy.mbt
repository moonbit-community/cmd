///|
let crc_table : FixedArray[UInt32] = FixedArray::makei(256, i => {
  let mut value = i.reinterpret_as_uint() << 24
  for _ in 0..<8 {
    value = if (value & 0x80000000U) != 0U {
      (value << 1) ^ 0x04C11DB7U
    } else {
      value << 1
    }
  }
  value
})

///|
fn crc_update(value : UInt32, byte : Byte) -> UInt32 {
  (value << 8) ^
  crc_table[((value >> 24) ^ byte.to_uint()).reinterpret_as_int() & 255]
}

///|
fn crc_length(value : UInt32, length : UInt64) -> UInt32 {
  let mut crc = value
  let mut rest = length
  while rest != 0UL {
    crc = crc_update(crc, rest.to_byte())
    rest = rest >> 8
  }
  crc.lnot()
}

///|
// Each successive table includes one more trailing zero byte. A big-endian
// word then advances the POSIX CRC by four bytes in independent lookups.
let crc_slices : FixedArray[FixedArray[UInt32]] = {
  let slices = FixedArray::make(4, crc_table)
  for i in 1..<4 {
    slices[i] = FixedArray::makei(256, j => {
      crc_update(slices[i - 1][j], b'\x00')
    })
  }
  slices
}

///|
fn crc_chunk(crc : UInt32, bytes : Bytes) -> UInt32 {
  let mut value = crc
  let mut offset = 0
  while bytes.length() - offset >= 4 {
    let word = (value ^ bytes.unsafe_read_uint32_be(offset)).reinterpret_as_int()
    value = crc_slices[3][(word >> 24) & 255] ^
      crc_slices[2][(word >> 16) & 255] ^
      crc_slices[1][(word >> 8) & 255] ^
      crc_slices[0][word & 255]
    offset += 4
  }
  for i in offset..<bytes.length() {
    value = crc_update(value, bytes[i])
  }
  value
}

///|
fn posix_crc_hasher() -> Hasher {
  let mut crc = 0U
  {
    update: bytes => crc = crc_chunk(crc, bytes),
    finish: length => integer_digest(crc_length(crc, length), 4),
  }
}

///|
fn bsd_hasher() -> Hasher {
  let mut sum = 0U
  {
    update: bytes => {
      for byte in bytes {
        sum = (((sum >> 1) | ((sum & 1U) << 15)) + byte.to_uint()) & 65535U
      }
    },
    finish: _ => integer_digest(sum, 2),
  }
}

///|
fn sysv_hasher() -> Hasher {
  let mut sum = 0U
  {
    update: bytes => {
      for byte in bytes {
        sum += byte.to_uint()
      }
    },
    finish: _ => {
      let folded = (sum & 65535U) + (sum >> 16)
      integer_digest((folded & 65535U) + (folded >> 16), 2)
    },
  }
}

///|
fn integer_digest(value : UInt32, size : Int32) -> Bytes {
  Bytes::makei(size, i => (value >> ((size - i - 1) * 8)).to_byte())
}
