///|
// Strategy: column-table-plans
pub struct Field {
  priv data : BytesView
  priv width : Int32
}

///|
// Measure the normalized snapshot directly so field offsets remain byte offsets.
fn table_width(data : BytesView, profile : @textwidth.Profile) -> Int32 {
  let mut width = 0
  let mut i = 0
  while i < data.length() {
    let byte = data[i]
    if profile == Utf8 && byte >= 128 {
      let (ch, len) = profile.next(data, i)
      width += @textwidth.cells(ch, fallback=0)
      i += len
      continue
    }
    i += 1
    if byte >= b' ' && byte <= b'~' {
      width += 1
    } else if i < data.length() && data[i] == b'[' {
      let mut end = i + 1
      while end < data.length() && data[end] != b'm' {
        end += 1
      }
      if end < data.length() {
        i = end + 1
      }
    }
  }
  width
}

///|
#valtype
priv struct FieldSpan {
  start : Int32
  end : Int32
  next : Int32
  present : Bool
}

///|
#inline
fn Separator::next_field(
  self : Separator,
  data : BytesView,
  from : Int32,
  column : Int32,
) -> FieldSpan {
  let mut start = from
  for i = from; i < data.length(); {
    let byte = data[i].to_int()
    let (separator, len) = if byte < 128 || self.wide.is_empty() {
      (byte < 128 && self.members[byte], 1)
    } else {
      let (ch, len) = self.profile.next(data, i)
      (ch is Some(c) && self.wide.contains(c), len)
    }
    if separator {
      if self.preserve_empty || i > start {
        if column + 1 == self.limit {
          return {
            start,
            end: data.length(),
            next: data.length() + 1,
            present: true,
          }
        }
        return { start, end: i, next: i + len, present: true, }
      }
      start = i + len
    }
    continue i + len
  }
  {
    start,
    end: data.length(),
    next: data.length() + 1,
    present: start <= data.length() &&
    (self.preserve_empty || start < data.length()),
  }
}

///|
pub fn Separator::table_fields(
  self : Separator,
  data : BytesView,
) -> Array[Field] {
  let fields : Array[Field] = []
  for span = self.next_field(data, 0, 0)
      span.present
      span = self.next_field(data, span.next, fields.length()) {
    let field = data[span.start:span.end]
    fields.push({ data: field, width: table_width(field, self.profile), })
  }
  fields
}
