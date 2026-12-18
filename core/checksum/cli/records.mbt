///|
fn encode_filename(name : String) -> (String, Bool) {
  if !name.contains("\\") && !name.contains("\n") && !name.contains("\r") {
    return (name, false)
  }
  let output = StringBuilder()
  for char in name {
    match char {
      '\\' => output.write_string("\\\\")
      '\n' => output.write_string("\\n")
      '\r' => output.write_string("\\r")
      _ => output.write_char(char)
    }
  }
  (output.to_string(), true)
}

///|
fn decode_filename(value : StringView) -> String? {
  let chars = value.iter()
  let output = StringBuilder()
  while chars.next() is Some(char) {
    if char == '\\' {
      match chars.next() {
        Some('\\') => output.write_char('\\')
        Some('n') => output.write_char('\n')
        Some('r') => output.write_char('\r')
        _ => return None
      }
    } else {
      output.write_char(char)
    }
  }
  Some(output.to_string())
}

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
fn legacy_fields(algorithm : Digest, bytes : Bytes, length : UInt64) -> String {
  let mut value = 0U
  for byte in bytes {
    value = (value << 8) | byte.to_uint()
  }

  let number = value.to_string()
  let count = match algorithm {
    Bsd =>
      (length / 1024UL + (if length % 1024UL != 0UL { 1UL } else { 0UL })).to_string()
    Sysv =>
      (length / 512UL + (if length % 512UL != 0UL { 1UL } else { 0UL })).to_string()
    _ => length.to_string()
  }
  if algorithm is Bsd {
    "0".repeat((5 - number.length()).max(0)) +
    number +
    " " +
    " ".repeat((5 - count.length()).max(0)) +
    count
  } else {
    number + " " + count
  }
}

///|
priv enum RecordStyle {
  Legacy(implicit_stdin~ : Bool)
  Tagged
  Untagged(binary~ : Bool)
}

///|
fn output_record(
  spec : DigestSpec,
  bytes : Bytes,
  length : UInt64,
  source : String,
  style : RecordStyle,
  zero~ : Bool = false,
  base64~ : Bool = false,
) -> String {
  let end = if zero { "\u0000" } else { "\n" }
  if style is Legacy(implicit_stdin~) {
    let fields = legacy_fields(spec.algorithm, bytes, length)
    return if implicit_stdin {
      fields + end
    } else {
      "\{fields} \{source}\{end}"
    }
  }
  let digest = if base64 {
    @base64.encode(bytes[:])
  } else {
    @hex.encode(bytes)
  }
  let (name, escaped) = if zero {
    (source, false)
  } else {
    encode_filename(source)
  }
  let prefix = if escaped { "\\" } else { "" }
  if style is Untagged(binary~) {
    let marker = if binary { "*" } else { " " }
    "\{prefix}\{digest} \{marker}\{name}\{end}"
  } else {
    "\{prefix}\{digest_tag(spec)} (\{name}) = \{digest}\{end}"
  }
}
