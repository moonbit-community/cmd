///|
fn excluded(patterns : Array[@fswalk.Glob], path : String) -> Bool {
  let mut offset = 0
  while offset < path.length() {
    let suffix = path[offset:].to_owned()
    if patterns.any(p => p.matches(suffix)) {
      return true
    }
    match suffix.find("/") {
      None => break
      Some(i) => offset += i + 1
    }
  }
  false
}
