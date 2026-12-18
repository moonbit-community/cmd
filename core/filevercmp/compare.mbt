///|
fn priority(name : Bytes) -> Int32 {
  match name {
    [] => 0
    [b'.'] => 1
    [b'.', b'.'] => 2
    [b'.', ..] => 3
    _ => 4
  }
}

///|
// Compare the stem first when a name has one or more file extensions.
fn stem_end(name : Bytes) -> Int32 {
  let mut end = name.length()
  while end > 1 {
    guard name[:end].rev_find(b".") is Some(dot) &&
      dot > 0 &&
      dot + 1 < end &&
      name[dot + 1] is (b'a'..<=b'z' | b'A'..<=b'Z' | b'~') else {
      break
    }
    for i in (dot + 2)..<end {
      guard name[i] is (b'0'..<=b'9' | b'a'..<=b'z' | b'A'..<=b'Z' | b'~') else {
        return end
      }
    }
    end = dot
  }
  end
}

///|
fn rank(name : BytesView, index : Int32) -> Int32 {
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
fn compare_parts(left : BytesView, right : BytesView) -> Int32 {
  let mut li = 0
  let mut ri = 0
  while li < left.length() || ri < right.length() {
    while (li < left.length() && !digit(left[li])) ||
          (ri < right.length() && !digit(right[ri])) {
      let order = rank(left, li) - rank(right, ri)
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
/// Compare GNU filename versions. Equal numeric runs ignore leading zeros.
pub fn compare(left : Bytes, right : Bytes) -> Int32 {
  let order = priority(left) - priority(right)
  if order != 0 {
    return order
  }
  let lend = stem_end(left)
  let rend = stem_end(right)
  if lend < left.length() || rend < right.length() {
    let stem = compare_parts(left[:lend], right[:rend])
    if stem != 0 {
      return stem
    }
  }
  compare_parts(left[:], right[:])
}

///|
fn digit(byte : Byte) -> Bool {
  byte is (b'0'..<=b'9')
}
