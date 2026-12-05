///|
#derive(Eq)
pub(all) enum CommonLines {
  Both
  Left
  Omit
}

///|
priv struct Columns {
  out : @buffer.Buffer
  half : Int64
  right : Int64
  options : CompareOptions
  profile : @textwidth.Profile
}

///|
fn Columns::padding(self : Columns, from : Int64, to : Int64) -> Unit {
  let mut column = from
  if !self.options.expand_tabs {
    let tab = self.options.tabsize
    while tab - column % tab <= to - column {
      self.out.write_byte(b'\t')
      column += tab - column % tab
    }
  }
  while column < to {
    self.out.write_byte(b' ')
    column += 1
  }
}

///|
fn Columns::field(self : Columns, line : Line, indent : Int64) -> Int64 {
  let value = line.output_value(self.options)
  let mut cursor = 0L
  let mut printed = 0L
  let mut i = 0
  while i < value.length() {
    match value[i] {
      b'\r' => {
        self.out.write_byte(b'\r')
        self.padding(0, indent)
        cursor = 0
        printed = 0
      }
      b'\t' => {
        let advance = self.options.tabsize - cursor % self.options.tabsize
        guard cursor <= @int64.MAX_VALUE - advance else { return printed }
        let stop = cursor + advance
        if cursor == printed {
          if self.options.expand_tabs {
            let end = stop.min(self.half)
            self.padding(printed, end)
            // An expanded tab ends at the clipped edge of this field.
            cursor = end
            printed = end
            i += 1
            continue
          } else if stop < self.half {
            self.out.write_byte(b'\t')
            printed = stop
          }
        }
        cursor = stop
      }
      b'\x08' =>
        if cursor > 0 {
          cursor -= 1
          if cursor < self.half {
            if cursor < printed {
              self.out.write_byte(b'\x08')
            } else {
              // A tab past the edge can leave columns to fill on backspace.
              while printed < cursor {
                self.out.write_byte(b' ')
                printed += 1
              }
            }
            printed = cursor
          }
        }
      b'\x00' | b'\x07' | b'\x0b' | b'\x0c' =>
        if cursor <= self.half {
          self.out.write_byte(value[i])
        }
      byte => {
        let (ch, len) = self.profile.next(value, i)
        let cells = if self.profile is CBytes {
          if byte is (b' '..<=b'~') || byte >= b'\x80' {
            1
          } else {
            0
          }
        } else if ch is None {
          1
        } else {
          @textwidth.cells(ch, fallback=0)
        }
        guard cursor <= @int64.MAX_VALUE - cells.to_int64() else {
          return printed
        }
        cursor += cells.to_int64()
        if cursor <= self.half {
          self.out.write_bytesview(value[i:i + len])
          printed = cursor
        }
        i += len
        continue
      }
    }
    i += 1
  }
  printed
}

///|
fn Columns::row(
  self : Columns,
  left : Line?,
  mark : Byte,
  right : Line?,
) -> Unit {
  let mut col = match left {
    Some(line) => self.field(line, 0)
    None => 0L
  }
  if mark != b' ' {
    let middle = (self.right + self.half - 1) / 2
    self.padding(col, middle)
    self.out.write_byte(mark)
    col = middle + 1
  }
  if right is Some(line) && !line.output_value(self.options).is_empty() {
    self.padding(col, self.right)
    ignore(self.field(line, self.right))
  }
  if left is Some({ terminated: true, .. }) ||
    right is Some({ terminated: true, .. }) {
    self.out.write_byte(b'\n')
  }
}

///|
fn Columns::group(
  self : Columns,
  left : ArrayView[Line],
  right : ArrayView[Line],
  common : CommonLines?,
) -> Unit {
  match common {
    Some(Omit) => return
    Some(Left) => {
      for line in left {
        self.row(Some(line), b'(', None)
      }
      return
    }
    _ => ()
  }
  let pairs = left.length().min(right.length())
  for i in 0..<pairs {
    let mark = if common is Some(Both) {
      b' '
    } else if left[i].terminated == right[i].terminated {
      b'|'
    } else if left[i].terminated {
      b'/'
    } else {
      b'\\'
    }
    self.row(Some(left[i]), mark, Some(right[i]))
  }
  for line in left[pairs:] {
    self.row(Some(line), if common is Some(Both) { b'(' } else { b'<' }, None)
  }
  for line in right[pairs:] {
    self.row(None, if common is Some(Both) { b')' } else { b'>' }, Some(line))
  }
}

///|
pub fn side_by_side(
  left : Array[Line],
  right : Array[Line],
  script : EditScript,
  width~ : Int64,
  common~ : CommonLines,
  options~ : CompareOptions,
) -> Bytes {
  // Align the right column to a tab stop and leave at least three columns
  // between the two fields. Split the sum before adding for very wide screens.
  let alignment = if options.expand_tabs { 1L } else { options.tabsize }
  let gap = alignment + 3
  let center = width / 2 + gap / 2 + (width % 2 + gap % 2) / 2
  let start = center - center % alignment
  let half = (start - 3).min(width - start).max(0)
  let columns : Columns = {
    out: @buffer.Buffer(),
    half,
    right: if half == 0 {
      width
    } else {
      start
    },
    options,
    profile: @textwidth.current(),
  }
  let mut a = script.prefix
  let mut b = a
  let mut shown_a = 0
  let mut shown_b = 0
  let mut i = 0
  while i < script.changes.length() {
    if script.changes[i] is Equal(_) {
      a += 1
      b += 1
      i += 1
      continue
    }
    let first_a = a
    let first_b = b
    let mut changed = false
    while i < script.changes.length() {
      let edit = script.changes[i]
      match edit {
        Equal(_) => break
        Remove(_) => a += 1
        Add(_) => b += 1
      }
      changed = changed || meaningful(edit, options)
      i += 1
    }
    if changed {
      columns.group(left[shown_a:first_a], right[shown_b:first_b], Some(common))
      columns.group(left[first_a:a], right[first_b:b], None)
      shown_a = a
      shown_b = b
    }
  }
  columns.group(left[shown_a:], right[shown_b:], Some(common))
  columns.out.to_bytes()
}
