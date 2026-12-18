///|
pub(all) enum Algorithm {
  Md5
  Sha1
  Sha256
  Sha512
}

///|
pub fn Algorithm::label(self : Algorithm) -> String {
  match self {
    Md5 => "MD5"
    Sha1 => "SHA1"
    Sha256 => "SHA256"
    Sha512 => "SHA512"
  }
}

///|
pub(all) enum Digest {
  Bsd
  Sysv
  Crc
  Crc32b
  Fixed(Algorithm)
  Sha224
  Sha384
  Sha2
  Sha3
  Blake2b
  Sm3
}

///|
pub(all) struct DigestSpec {
  algorithm : Digest
  bits : Int32
}

///|
pub fn Digest::label(self : Digest) -> String {
  match self {
    Bsd => "BSD"
    Sysv => "SYSV"
    Crc => "CRC"
    Crc32b => "CRC32B"
    Fixed(algorithm) => algorithm.label()
    Sha224 => "SHA224"
    Sha384 => "SHA384"
    Sha2 => "SHA2"
    Sha3 => "SHA3"
    Blake2b => "BLAKE2b"
    Sm3 => "SM3"
  }
}

///|
pub fn Digest::default_bits(self : Digest) -> Int32 {
  match self {
    Bsd | Sysv => 16
    Crc | Crc32b => 32
    Fixed(Md5) => 128
    Fixed(Sha1) => 160
    Fixed(Sha256) | Sm3 => 256
    Fixed(Sha512) | Sha2 | Sha3 | Blake2b => 512
    Sha224 => 224
    Sha384 => 384
  }
}

///|
pub fn Digest::legacy(self : Digest) -> Bool {
  self is (Bsd | Sysv | Crc | Crc32b)
}

///|
/// SHA2 and SHA3 select a variant. Other digests accept whole-byte widths
/// up to their full size, including prefixes of fixed digests.
pub fn Digest::supports_bits(self : Digest, bits : Int32) -> Bool {
  match self {
    Sha2 | Sha3 => bits is (224 | 256 | 384 | 512)
    _ => bits > 0 && bits % 8 == 0 && bits <= self.default_bits()
  }
}
