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
fn Algorithm::hex_length(self : Algorithm) -> Int32 {
  match self {
    Md5 => 32
    Sha1 => 40
    Sha256 => 64
    Sha512 => 128
  }
}
