///|
fn looks_like_pattern(name : Bytes) -> Bool {
  for i = 0; i < name.length(); {
    match name[i] {
      b'*' | b'?' | b'[' => return true
      b'\\' => continue i + 2
      _ => continue i + 1
    }
  }
  false
}

///|
priv struct NameQuoting {
  mut style : @quoting.Style
  extra : Set[Byte]
  profile : @textwidth.Profile
}

///|
fn NameQuoting::name(
  self : NameQuoting,
  raw : BytesView,
  colon~ : Bool = false,
) -> Bytes {
  let extra = if colon && !self.extra.contains(b':') {
    let with_colon = self.extra.copy()
    with_colon.insert(b':')
    with_colon
  } else {
    self.extra
  }
  self.style.quote(raw, profile=self.profile, extra~)
}
