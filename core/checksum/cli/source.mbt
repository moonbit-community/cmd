///|
using @checksum {type Algorithm, type Digest, type DigestSpec}

///|
fn digest_tag(spec : DigestSpec) -> String {
  match spec.algorithm {
    Sha2 => "SHA\{spec.bits}"
    Sha3 => "SHA3-\{spec.bits}"
    Blake2b if spec.bits != 512 => "BLAKE2b-\{spec.bits}"
    _ => spec.algorithm.label()
  }
}

///|
async fn digest_source(
  spec : DigestSpec,
  path : String,
  on_open? : async () -> Unit,
) -> (Bytes, UInt64) {
  let file = if path == "-" {
    None
  } else {
    Some(@fs.open(path, mode=ReadOnly))
  }
  defer (if file is Some(f) { f.close() })
  if on_open is Some(report) {
    report()
  }
  let reader : &@io.BinaryReader = match file {
    Some(f) if f.kind() is Directory => raise DigestError("Is a directory")
    Some(f) => (f : &@io.BinaryReader)
    None => (@stdio.stdin : &@io.BinaryReader)
  }
  @checksum.digest_reader(spec, reader)
}

///|
priv suberror DigestError {
  DigestError(String)
}

///|
fn error_message(error : Error) -> String {
  let error = @stream.transport_cause(error)
  match error {
    DigestError(message) => message
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    _ => error.to_string()
  }
}

///|
fn legacy_number(bytes : Bytes) -> UInt32 {
  let mut value = 0U
  for byte in bytes {
    value = (value << 8) | byte.to_uint()
  }
  value
}
