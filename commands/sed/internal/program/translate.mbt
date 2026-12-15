///|
pub struct Translation {
  priv profile : @textwidth.Profile
  priv replacements : Map[Int32, Bytes]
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
  let left = @bytere.bytes(normalize(from, TranslationText(delimiter)))
  let right = @bytere.bytes(normalize(to, TranslationText(delimiter)))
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
