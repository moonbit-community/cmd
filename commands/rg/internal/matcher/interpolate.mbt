///|
priv enum CapRef {
  Named(String)
  Number(Int32)
}

///|
fn is_valid_cap_letter(b : Byte) -> Bool {
  match b {
    b'0'..<=b'9' | b'a'..<=b'z' | b'A'..<=b'Z' | b'_' => true
    _ => false
  }
}

///|
/// Parses a capture reference at the start of `rep[i:]` (which must start
/// with `$`), returning the reference and the index just past it.
fn find_cap_ref(rep : Bytes, i : Int32) -> (CapRef, Int32)? {
  let n = rep.length()
  if n - i <= 1 || rep[i] != b'$' {
    return None
  }
  let mut j = i + 1
  let brace = rep[j] == b'{'
  if brace {
    j += 1
  }
  let mut cap_end = j
  while cap_end < n && is_valid_cap_letter(rep[cap_end]) {
    cap_end += 1
  }
  if cap_end == j {
    return None
  }
  if brace && (cap_end == n || rep[cap_end] != b'}') {
    return None
  }
  let end = if brace { cap_end + 1 } else { cap_end }
  let mut num = 0
  for byte in rep[j:cap_end] {
    let d = byte.to_int() - 48
    if d < 0 || d > 9 || num > (0x7FFFFFFF - d) / 10 {
      let name = StringBuilder(capacity=cap_end - j)
      for c in rep[j:cap_end] {
        name.write_char(c.to_int().unsafe_to_char())
      }
      return Some((Named(name.to_string()), end))
    }
    num = num * 10 + d
  }
  Some((Number(num), end))
}

///|
/// Interpolates capture references in `replacement` into `dst`. `append`
/// is called with a group index to write that group's text; `name_to_index`
/// resolves named groups.
pub fn interpolate(
  replacement : Bytes,
  append : (Int32, Buffer) -> Unit,
  name_to_index : (String) -> Int32?,
  dst : Buffer,
) -> Unit {
  let n = replacement.length()
  let mut i = 0
  while i < n {
    guard replacement[i:].find(b"$") is Some(relative) else { break }
    let j = i + relative
    dst.write_bytesview(replacement[i:j])
    i = j
    if i + 1 < n && replacement[i + 1] == b'$' {
      dst.write_byte(b'$')
      i += 2
      continue
    }
    match find_cap_ref(replacement, i) {
      None => {
        dst.write_byte(b'$')
        i += 1
      }
      Some((cap, end)) => {
        i = end
        match cap {
          Number(k) => append(k, dst)
          Named(name) => if name_to_index(name) is Some(k) { append(k, dst) }
        }
      }
    }
  }
  dst.write_bytesview(replacement[i:])
}
