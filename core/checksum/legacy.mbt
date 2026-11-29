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
fn posix_crc_hasher() -> Hasher {
  let mut crc = 0U
  let mut length = 0UL
  {
    update: bytes => {
      length += bytes.length().to_uint64()
      for byte in bytes {
        crc = crc_update(crc, byte)
      }
    },
    finish: () => integer_digest(crc_length(crc, length), 4),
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
    finish: () => integer_digest(sum, 2),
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
    finish: () => {
      let folded = (sum & 65535U) + (sum >> 16)
      integer_digest((folded & 65535U) + (folded >> 16), 2)
    },
  }
}

///|
fn integer_digest(value : UInt32, size : Int32) -> Bytes {
  Bytes::makei(size, i => (value >> ((size - i - 1) * 8)).to_byte())
}
