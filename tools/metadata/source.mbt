///|
fn tokens(source : String) -> Array[StringView] raise {
  let result : Array[StringView] = []
  let mut index = 0
  while index < source.length() {
    let unit = source[index]
    if unit is (' ' | '\t' | '\r' | '\n') {
      index += 1
      continue
    }
    if source[index:].has_prefix("//") {
      while index < source.length() && source[index] != '\n' {
        index += 1
      }
      continue
    }
    let start = index
    if unit is ('\"' | '\'') {
      index += 1
      let mut closed = false
      while index < source.length() {
        if source[index] == '\\' {
          index += 2
          continue
        }
        if source[index] == unit {
          index += 1
          closed = true
          break
        }
        index += 1
      }
      guard closed else { fail("unterminated source literal") }
    } else if source[index:].has_prefix("#|") || source[index:].has_prefix("$|") {
      while index < source.length() && source[index] != '\n' {
        index += 1
      }
    } else if unit is ('a'..<='z' | 'A'..<='Z' | '_' | '0'..<='9') {
      index += 1
      while index < source.length() &&
            source[index] is ('a'..<='z' | 'A'..<='Z' | '_' | '0'..<='9') {
        index += 1
      }
    } else {
      index += 1
    }
    // moon fmt can omit the trailing comma in a compact collection.
    if unit is (']' | ')' | '}') && result.last() == Some(",") {
      ignore(result.pop())
    }
    result.push(source[start:index])
  }
  result
}

///|
fn quoted(value : String) -> String {
  Json(value).stringify()
}

///|
async fn output(path : String, content : String, check : Bool) -> Unit {
  if @fs.exists(path) {
    let current = @fs.read_file(path).text()
    if current == content {
      return
    }
    if path.has_suffix(".mbt") && tokens(current) == tokens(content) {
      return
    }
  }
  guard !check else { fail("generated metadata drift: " + path) }
  @fs.write_file(path, content)
}
