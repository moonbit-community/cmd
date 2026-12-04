///|
fn excluded(patterns : @fswalk.Exclusions, path : String) -> Bool {
  let mut offset = 0
  while offset < path.length() {
    let suffix = path[offset:].to_owned()
    if patterns.matches(suffix) {
      return true
    }
    match suffix.find("/") {
      None => break
      Some(i) => offset += i + 1
    }
  }
  false
}
