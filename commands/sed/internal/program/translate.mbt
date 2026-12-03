///|
pub struct Translation {
  priv profile : @textwidth.Profile
  priv replacements : Map[Int32, Bytes]
}

///|
fn translation_bytes(text : String, delimiter : UInt16) -> Bytes {
  let out = @buffer.Buffer()
  let mut i = 0
  while i < text.length() {
    let byte = text[i].to_int()
    i += 1
    if byte != 92 || i == text.length() {
      out.write_byte(byte.to_byte())
      continue
    }
    let escape = text[i]
    i += 1
    let value = match escape {
      c if c == delimiter => c.to_int()
      'a' => 7
      'f' => 12
      'n' => 10
      'r' => 13
      't' => 9
      'v' => 11
      'c' if i < text.length() => {
        let ch = text[i].to_int().unsafe_to_char().to_ascii_uppercase()
        i += 1
        ch.to_int() ^ 64
      }
      'o' | 'x' | 'd' => {
        let base = match escape {
          'o' => 8
          'x' => 16
          _ => 10
        }
        let start = i
        let mut n = 0
        while i < text.length() && i - start < (if base == 16 { 2 } else { 3 }) {
          let digit = match text[i] {
            '0'..<='9' as c => c.to_int() - 48
            'a'..<='f' as c => c.to_int() - 87
            'A'..<='F' as c => c.to_int() - 55
            _ => break
          }
          if digit >= base {
            break
          }
          n = n * base + digit
          i += 1
        }
        if start == i {
          escape.to_int()
        } else {
          n
        }
      }
      c => c.to_int()
    }
    out.write_byte(value.to_byte())
  }
  out.to_bytes()
}

///|
fn unit(
  profile : @textwidth.Profile,
  bytes : BytesView,
  index : Int32,
) -> (Int32, Int32) {
  let (ch, width) = profile.next(bytes, index)
  // Malformed UTF-8 bytes remain distinct from every valid scalar.
  (
    match ch {
      Some(c) => c.to_int()
      None => -1 - bytes[index].to_int()
    },
    width,
  )
}

///|
fn Translation::new(
  from : String,
  to : String,
  delimiter : UInt16,
) -> Translation raise SedError {
  let left = translation_bytes(from, delimiter)
  let right = translation_bytes(to, delimiter)
  let profile = @textwidth.current()
  let replacements : Map[Int32, Bytes] = Map([])
  let mut i = 0
  let mut j = 0
  while i < left.length() && j < right.length() {
    let (key, n) = unit(profile, left, i)
    let (_, m) = profile.next(right, j)
    if profile is CBytes || !replacements.contains(key) {
      replacements[key] = right[j:j + m].to_owned()
    }
    i += n
    j += m
  }
  guard i == left.length() && j == right.length() else {
    fail("strings for `y' command are different lengths")
  }
  { profile, replacements, }
}

///|
pub fn Translation::apply(self : Translation, space : Space) -> Space {
  let bytes = match space.data {
    Some(data) => data
    None => @bytere.bytes(space.text()[:])[:]
  }
  let out = @buffer.Buffer(capacity=bytes.length())
  let mut index = 0
  let mut start = 0
  while index < bytes.length() {
    let (key, width) = unit(self.profile, bytes, index)
    if self.replacements.get(key) is Some(value) {
      out.write_bytesview(bytes[start:index])
      out.write_bytesview(value)
      start = index + width
    }
    index += width
  }
  if start == 0 {
    return space
  }
  out.write_bytesview(bytes[start:])
  Space::from_bytes(out.to_bytes()[:], space.terminated)
}
