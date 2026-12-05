///|
fn version_priority(name : Bytes) -> Int32 {
  if name.is_empty() {
    0
  } else if name == b"." {
    1
  } else if name == b".." {
    2
  } else if name[0] == b'.' {
    3
  } else {
    4
  }
}

///|
// Compare the stem first when a name has one or more file extensions.
fn version_stem_end(name : Bytes) -> Int32 {
  let mut end = name.length()
  while end > 0 {
    let mut start = end
    while start > 0 &&
          (
            name[start - 1] is (b'0'..<=b'9' | b'a'..<=b'z' | b'A'..<=b'Z') ||
            name[start - 1] == b'~'
          ) {
      start -= 1
    }
    if start == end ||
      start <= 1 ||
      name[start - 1] != b'.' ||
      digit(name[start]) {
      break
    }
    end = start - 1
  }
  end
}

///|
fn version_rank(name : BytesView, index : Int32) -> Int32 {
  if index == name.length() {
    return -1
  }
  let byte = name[index]
  match byte {
    b'~' => -2
    b'0'..<=b'9' => 0
    b'A'..<=b'Z' | b'a'..<=b'z' => byte.to_int()
    _ => 256 + byte.to_int()
  }
}

///|
fn compare_version_parts(left : BytesView, right : BytesView) -> Int32 {
  let mut li = 0
  let mut ri = 0
  while li < left.length() || ri < right.length() {
    while (li < left.length() && !digit(left[li])) ||
          (ri < right.length() && !digit(right[ri])) {
      let order = version_rank(left, li) - version_rank(right, ri)
      if order != 0 {
        return order
      }
      li += 1
      ri += 1
    }
    while li < left.length() && left[li] == b'0' {
      li += 1
    }
    while ri < right.length() && right[ri] == b'0' {
      ri += 1
    }
    let lstart = li
    let rstart = ri
    while li < left.length() && digit(left[li]) {
      li += 1
    }
    while ri < right.length() && digit(right[ri]) {
      ri += 1
    }
    let length_order = li - lstart - (ri - rstart)
    if length_order != 0 {
      return length_order
    }
    let digits = left[lstart:li].lexical_compare(right[rstart:ri])
    if digits != 0 {
      return digits
    }
  }
  0
}

///|
/// Sort two names in GNU filename-version order.
pub fn compare(left : Bytes, right : Bytes) -> Int32 {
  let priority = version_priority(left) - version_priority(right)
  if priority != 0 {
    return priority
  }
  let lend = version_stem_end(left)
  let rend = version_stem_end(right)
  if lend < left.length() || rend < right.length() {
    let stem = compare_version_parts(left[:lend], right[:rend])
    if stem != 0 {
      return stem
    }
  }
  compare_version_parts(left[:], right[:])
}

///|
fn digit(byte : Byte) -> Bool {
  byte is (b'0'..<=b'9')
}
