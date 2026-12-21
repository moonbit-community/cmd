///|
// Strategy: patch-byte-records

///|
#derive(Eq)
priv struct Line {
  value : BytesView
  terminated : Bool
}

///|
fn lines(data : Bytes) -> Array[Line] {
  let result : Array[Line] = []
  let mut start = 0
  while data[start:].find(b"\n") is Some(relative) {
    let end = start + relative
    result.push({ value: data[start:end], terminated: true, })
    start = end + 1
  }
  if start < data.length() {
    result.push({ value: data[start:], terminated: false, })
  }
  result
}

///|
fn Line::content(self : Line, strip_cr : Bool) -> BytesView {
  if strip_cr && self.terminated && self.value.has_suffix(b"\r") {
    self.value[:self.value.length() - 1]
  } else {
    self.value
  }
}

///|
fn Line::text(self : Line, strip_cr : Bool) -> String {
  @bytere.text(self.content(strip_cr))
}
