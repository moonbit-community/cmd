///|
#derive(Eq)
pub(all) enum Sort {
  Name
  Version
  Size
  Modified
  Changed
  Unsorted
}

///|
#derive(Eq)
pub(all) enum Group {
  Mixed
  DirectoriesFirst
  FilesFirst
}

///|
pub(all) struct Key {
  name : Bytes
  directory : Bool
  number : Int64
}

///|
priv enum Digits {
  Outside
  Integer
  Zeros
  Fraction
}

///|
/// strverscmp treats a digit run starting with zero as a fractional part.
fn versions(left : Bytes, right : Bytes) -> Int32 {
  let mut state = Outside
  let mut pos = 0
  while pos < left.length() && pos < right.length() && left[pos] == right[pos] {
    let byte = left[pos]
    state = if !(byte is (b'0'..<=b'9')) {
      Outside
    } else {
      match state {
        Outside => if byte == b'0' { Zeros } else { Integer }
        Zeros if byte != b'0' => Fraction
        other => other
      }
    }
    pos += 1
  }
  let a = left.get(pos).unwrap_or(b'\x00')
  let b = right.get(pos).unwrap_or(b'\x00')
  if a == b {
    return 0
  }
  let digit_a = a is (b'0'..<=b'9')
  let digit_b = b is (b'0'..<=b'9')
  if state is Zeros && digit_a != digit_b {
    return if digit_a { -1 } else { 1 }
  }
  if state is Integer ||
    (state is Outside && a is (b'1'..<=b'9') && b is (b'1'..<=b'9')) {
    let mut end = pos
    while end < left.length() &&
          end < right.length() &&
          left[end] is (b'0'..<=b'9') &&
          right[end] is (b'0'..<=b'9') {
      end += 1
    }
    if end < left.length() && left[end] is (b'0'..<=b'9') {
      return 1
    }
    if end < right.length() && right[end] is (b'0'..<=b'9') {
      return -1
    }
  }
  a.compare(b)
}

///|
pub fn Sort::compare(
  self : Sort,
  left : Key,
  right : Key,
  group~ : Group,
  reverse~ : Bool,
) -> Int32 {
  if self == Unsorted {
    return 0
  }
  if left.directory != right.directory && group != Mixed {
    return if left.directory == (group == DirectoriesFirst) { -1 } else { 1 }
  }
  let by_key = match self {
    Size => right.number.compare(left.number)
    Modified | Changed => left.number.compare(right.number)
    Version => versions(left.name, right.name)
    _ => 0
  }
  let result = if by_key == 0 {
    left.name.lexical_compare(right.name)
  } else {
    by_key
  }
  if reverse {
    -result
  } else {
    result
  }
}
