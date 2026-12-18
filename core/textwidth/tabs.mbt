///|
pub(all) suberror TabError {
  TabError(String)
}

///|
pub struct TabStops {
  priv columns : Array[Int64]
  priv tail : TabTail
}

///|
priv enum TabTail {
  Finite
  Repeat(width~ : Int64, origin~ : Int64)
}

///|
priv enum TabSpecifier {
  Column
  AbsoluteInterval
  RelativeInterval
}

///|
/// Parse ascending tab stops, including an aligned /N or a relative +N tail.
pub fn TabStops::parse(
  values : ArrayView[String],
  default_width~ : Int32,
) -> TabStops raise TabError {
  let columns : Array[Int64] = []
  let mut absolute_interval = 0L
  let mut increment = 0L
  for text in values {
    let mut offset = 0
    // A prefix persists across separators, but a new -t starts in column mode.
    let mut specifier : TabSpecifier = Column
    while offset < text.length() {
      if text[offset] is (',' | ' ' | '\t') {
        offset += 1
        continue
      }
      if text[offset] is ('/' | '+') {
        specifier = if text[offset] == '/' {
          AbsoluteInterval
        } else {
          RelativeInterval
        }
        offset += 1
        continue
      }
      let start = offset
      while offset < text.length() && text[offset] is ('0'..<='9') {
        offset += 1
      }
      if offset == start {
        raise TabError(
          "tab size contains invalid character(s): '\{text[offset:]}'",
        )
      }
      let number = text[start:offset]
      let value = @string.parse_int64(number) catch {
        _ => raise TabError("tab stop is too large '\{number}'")
      }
      if offset < text.length() && !(text[offset] is (',' | ' ' | '\t')) {
        if text[offset] is ('/' | '+') {
          raise TabError(
            "'\{text[offset:offset + 1]}' specifier not at start of number: '\{text[offset:]}'",
          )
        }
        raise TabError(
          "tab size contains invalid character(s): '\{text[offset:]}'",
        )
      }
      match specifier {
        AbsoluteInterval => {
          if absolute_interval != 0 {
            raise TabError("'/' specifier only allowed with the last value")
          }
          absolute_interval = value
        }
        RelativeInterval => {
          if increment != 0 {
            raise TabError("'+' specifier only allowed with the last value")
          }
          increment = value
        }
        Column => columns.push(value)
      }
    }
  }
  let mut previous = 0L
  for stop in columns {
    if stop == 0 {
      raise TabError("tab size cannot be 0")
    }
    if stop <= previous {
      raise TabError("tab sizes must be ascending")
    }
    previous = stop
  }
  // GNU treats a zero suffix as absent. A lone stop then sets the period.
  match (columns[:], absolute_interval, increment) {
    ([], 0, 0) => {
      guard default_width > 0 else {
        raise TabError("tab size must be positive")
      }
      { columns, tail: Repeat(width=default_width.to_int64(), origin=0), }
    }
    ([width], 0, 0) => { columns: [], tail: Repeat(width~, origin=0), }
    (_, 0, 0) => { columns, tail: Finite, }
    (_, width, 0) => { columns, tail: Repeat(width~, origin=0), }
    (_, 0, width) => { columns, tail: Repeat(width~, origin=previous), }
    _ => raise TabError("'/' specifier is mutually exclusive with '+'")
  }
}

///|
/// Find the first stop strictly after a nonnegative display column.
pub fn TabStops::next(
  stops : TabStops,
  column : Int64,
) -> Int64? raise TabError {
  let columns = stops.columns
  // Keep the first strictly greater stop in [lo, hi]. Backspace can move
  // a caller to an earlier stop, so the search has no shared cursor.
  if !columns.is_empty() && column < columns[columns.length() - 1] {
    for lo = 0, hi = columns.length() - 1; lo < hi; {
      let mid = lo + (hi - lo) / 2
      if column < columns[mid] {
        continue lo, mid
      }
      continue mid + 1, hi
    } nobreak {
      return Some(columns[lo])
    }
  }
  guard stops.tail is Repeat(width~, origin~) else {
    if column == @int64.MAX_VALUE {
      raise TabError("input line is too long")
    }
    return None
  }
  let distance = width - (column - origin) % width
  if column > @int64.MAX_VALUE - distance {
    raise TabError("input line is too long")
  }
  Some(column + distance)
}
