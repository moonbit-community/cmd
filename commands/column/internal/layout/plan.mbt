///|
const FIELD_PLAN_INITIAL_BYTES : Int32 = 1024

///|
// Three little-endian Int32 values: start, end, display width.
const FIELD_PLAN_ENTRY_BYTES : Int32 = 12

///|
pub fn Separator::observe_fields(
  self : Separator,
  data : BytesView,
  widths : Array[Int32],
  budget : Int32?,
) -> Bytes? {
  let capacity = budget.unwrap_or(0)
  let mut plan = if capacity >= FIELD_PLAN_ENTRY_BYTES {
    Some(@buffer.Buffer(capacity=capacity.min(FIELD_PLAN_INITIAL_BYTES)))
  } else {
    None
  }
  let mut column = 0
  for span = self.next_field(data, 0, column)
      span.present
      span = self.next_field(data, span.next, column) {
    let width = table_width(data[span.start:span.end], self.profile)
    if column == widths.length() {
      widths.push(width)
    } else {
      widths[column] = widths[column].max(width)
    }
    if plan is Some(buffer) {
      if capacity - buffer.length() >= FIELD_PLAN_ENTRY_BYTES {
        buffer.write_int_le(span.start)
        buffer.write_int_le(span.end)
        buffer.write_int_le(width)
      } else {
        plan = None
      }
    }
    column += 1
  }
  plan.map(buffer => buffer.to_bytes())
}

///|
pub fn fields_from_plan(data : BytesView, plan : Bytes) -> Array[Field] {
  // Every entry contains exactly three little-endian Int32 values.
  Array::makei(plan.length() / FIELD_PLAN_ENTRY_BYTES, i => {
    let offset = i * FIELD_PLAN_ENTRY_BYTES
    let start = plan.unsafe_read_uint32_le(offset).reinterpret_as_int()
    let end = plan.unsafe_read_uint32_le(offset + 4).reinterpret_as_int()
    {
      data: data[start:end],
      width: plan.unsafe_read_uint32_le(offset + 8).reinterpret_as_int(),
    }
  })
}
