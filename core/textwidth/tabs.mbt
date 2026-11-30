///|
pub(all) suberror TabError {
  TabError(String)
}

///|
pub struct TabStops {
  priv columns : Array[Int64]
  priv interval : Int64
  priv origin : Int64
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
      while offset < text.length() && text[offset] >= '0' && text[offset] <= '9' {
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
  if absolute_interval != 0 && increment != 0 {
    raise TabError("'/' specifier is mutually exclusive with '+'")
  }
  let interval = if absolute_interval != 0 {
    absolute_interval
  } else {
    increment
  }
  if columns.is_empty() {
    {
      columns,
      interval: if interval == 0 {
        guard default_width > 0 else {
          raise TabError("tab size must be positive")
        }
        default_width.to_int64()
      } else {
        interval
      },
      origin: 0L,
    }
  } else if columns.length() == 1 && interval == 0 {
    { columns: [], interval: columns[0], origin: 0L, }
  } else {
    { columns, interval, origin: if increment == 0L { 0L } else { previous }, }
  }
}

///|
/// Find the next stop after a nonnegative display column.
pub fn TabStops::next(
  stops : TabStops,
  column : Int64,
) -> Int64? raise TabError {
  for stop in stops.columns {
    if stop > column {
      return Some(stop)
    }
  }
  if stops.interval == 0 {
    if column == 9223372036854775807L {
      raise TabError("input line is too long")
    }
    return None
  }
  let distance = stops.interval - (column - stops.origin) % stops.interval
  if column > 9223372036854775807L - distance {
    raise TabError("input line is too long")
  }
  Some(column + distance)
}
