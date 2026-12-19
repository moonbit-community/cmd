///|
priv enum Content {
  Original(BytesView)
  Edited(String)
  Cached(BytesView, String)
}

///|
pub struct Space {
  priv mut content : Content
  terminated : Bool
}

///|
pub fn Space::from_bytes(data : BytesView, terminated : Bool) -> Space {
  { content: Original(data), terminated, }
}

///|
pub fn Space::from_text(text : String, terminated : Bool) -> Space {
  { content: Edited(text), terminated, }
}

///|
// Hold and pattern spaces can share immutable contents. A conversion only
// populates the cache, while edits always create a new space.
pub fn Space::text(self : Space) -> String {
  match self.content {
    Edited(text) | Cached(_, text) => text
    Original(data) => {
      let text = @bytere.text(data)
      self.content = Cached(data, text)
      text
    }
  }
}

///|
pub fn Space::bytes(self : Space) -> BytesView {
  match self.content {
    Original(data) | Cached(data, _) => data
    Edited(text) => {
      let bytes = FixedArray::makei(text.length(), i => text[i].to_byte()).unsafe_reinterpret_as_bytes()[:]
      self.content = Cached(bytes, text)
      bytes
    }
  }
}

///|
pub fn Space::append(
  self : Space,
  other : Space,
  separator~ : String = "\n",
) -> Space {
  Space::from_text(self.text() + separator + other.text(), other.terminated)
}
