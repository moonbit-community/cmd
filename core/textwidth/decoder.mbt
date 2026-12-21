///|
pub struct Decoder {
  priv profile : Profile
  priv mut carry : Bytes
}

///|
pub fn Decoder::Decoder(profile : Profile) -> Decoder {
  { profile, carry: b"", }
}

///|
/// Raw views are valid only during the callback. Each malformed byte is
/// reported separately. A partial scalar retains at most three bytes.
pub fn Decoder::feed(
  self : Decoder,
  data : BytesView,
  consume : (Char?, BytesView) -> Unit,
  eof~ : Bool = false,
) -> Unit {
  let pending = self.carry
  let mut offset = 0
  if !pending.is_empty() {
    // Only the first scalar can span the boundary. Any bytes left in a
    // rejected prefix are continuation bytes and are invalid on their own.
    let old = pending.length()
    let prefix = pending + data[:4 - old].to_owned()
    let (ch, len) = self.profile.next(prefix, 0, eof~)
    if len == 0 {
      self.carry = prefix
      return
    }
    self.carry = b""
    if ch is None {
      for i in 0..<old {
        consume(None, pending[i:i + 1])
      }
    } else {
      consume(ch, prefix[:len])
      offset = len - old
    }
  }
  while offset < data.length() {
    let (ch, len) = self.profile.next(data, offset, eof~)
    if len == 0 {
      self.carry = data[offset:].to_owned()
      return
    }
    consume(ch, data[offset:offset + len])
    offset += len
  }
}
