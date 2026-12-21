///|
fn sized_width(
  observed : Int32,
  minimum : Int32,
  hint : Double,
  strict : Bool,
) -> Int32 {
  if observed < minimum && !strict {
    minimum
  } else if hint >= 1.0 && minimum.to_double() < hint {
    observed.max(hint.min(2147483647.0).to_int())
  } else {
    observed
  }
}

///|
priv struct WidthSample {
  mut sum : Double
  mut squares : Double
  mut longest : Int32
  mut mean : Double
  mut deviation : Double
  minimum : Int32
}

///|
pub struct TableSizer {
  priv table : Table
  priv samples : Array[WidthSample]
  priv target : Int32
  priv natural : Int64
  priv mut records : Int64
}

///|
pub fn Table::sizer(
  self : Table,
  target : Int32,
  separator : Bytes,
) -> TableSizer? {
  let count = self.columns.length()
  guard target > 0 && count > 0 else { return None }
  let gaps = table_width(separator[:], self.profile).to_int64() *
    (count - 1).to_int64()
  let mut natural = gaps
  let mut minimum = gaps
  let mut visible_change = self.maxout
  for i, col in self.columns {
    natural += col.width.to_int64()
    minimum += col.minimum.to_int64()
    if !(col.overflow is Whole) ||
      (col.noextreme && (i + 1 < count || col.right)) {
      visible_change = true
    }
  }
  guard visible_change && (natural > target.to_int64() || self.maxout) else {
    return None
  }
  let samples = self.columns.map(col => {
    let mut floor = col.minimum
    if self.maxout && minimum > target.to_int64() && floor > 0 {
      floor -= 1
      minimum -= 1
    }
    WidthSample::{
      sum: 0.0,
      squares: 0.0,
      longest: 0,
      mean: 0.0,
      deviation: 0.0,
      minimum: floor,
    }
  })
  Some({ table: self, samples, target, natural, records: 0L, })
}

///|
pub fn TableSizer::observe(
  self : TableSizer,
  fields : Array[Field],
  depth~ : Int32,
) -> Unit {
  self.records += 1
  for i, column in self.table.columns {
    let cell = fields.get(column.source).map(field => field.width).unwrap_or(0)
    let width = if column.tree { cell + 2 * depth } else { cell }
    let sample = self.samples[i]
    sample.longest = sample.longest.max(width)
    let value = width.to_double()
    sample.sum += value
    sample.squares += value * value
  }
}

///|
fn WidthSample::step(
  self : WidthSample,
  col : DisplayColumn,
  rank : Int32,
  high_variance : Bool,
) -> Int32 {
  if col.width <= self.minimum ||
    (col.overflow is Whole && !col.noextreme) ||
    (high_variance && self.deviation < self.mean / 2.2) {
    0
  } else if rank == 0 {
    3
  } else {
    1
  }
}

///|
pub fn TableSizer::finish(self : TableSizer) -> Unit {
  let columns = self.table.columns
  let order = Array::makei(columns.length(), i => columns.length() - 1 - i)
  let target = self.target.to_int64()
  let mut total = self.natural
  if total > target || columns.iter().any(c => c.noextreme) {
    let n = self.records.to_double()
    for sample in self.samples {
      sample.mean = sample.sum / n
      if self.records > 1L {
        let variance = (sample.squares - sample.sum * sample.mean) / (n - 1.0)
        sample.deviation = variance.max(0.0).sqrt()
      }
    }
    // Equal scores favor the last displayed column.
    order.sort_by((a, b) => {
      let x = self.samples[a]
      let y = self.samples[b]
      let rank = (y.mean + 3.0 * y.deviation).compare(
        x.mean + 3.0 * x.deviation,
      )
      if rank == 0 {
        b.compare(a)
      } else {
        rank
      }
    })
  }
  for stage in 0..<5 {
    for rank, i in order {
      guard total > target else { break }
      let col = columns[i]
      let sample = self.samples[i]
      let selected = match stage {
        0 => rank == 0 && (col.noextreme || !(col.overflow is Whole))
        1 => col.noextreme && sample.deviation >= sample.mean / 2.0
        2 => col.noextreme
        _ =>
          !(col.overflow is Whole) &&
          col.hint > 0.0 &&
          col.hint < 1.0 &&
          col.width >= (col.hint * self.target.to_double()).to_int() &&
          (stage == 4 || sample.deviation >= sample.mean / 2.0)
      }
      if selected && sample.deviation >= 1.0 {
        let typical = (sample.mean + sample.deviation)
          .to_int()
          .min(sample.longest)
        let room = (col.width - typical.max(sample.minimum)).max(0)
        let take = room.to_int64().min(total - target)
        col.width -= take.to_int()
        total -= take
      }
    }
  }
  // Shrink high-variance columns first, then any remaining eligible columns.
  // Skip whole identical rounds for very long fields and small output widths.
  for high_variance in [true, false] {
    while total > target {
      let mut step = 0L
      let mut rounds = 0x7fffffff
      for rank, i in order {
        let col = columns[i]
        let sample = self.samples[i]
        let stride = sample.step(col, rank, high_variance)
        if stride > 0 {
          step += stride.to_int64()
          rounds = rounds.min((col.width - sample.minimum) / stride)
        }
      }
      guard step > 0L else { break }
      let skip = ((total - target - 1L) / step).min(rounds.to_int64()).to_int()
      for rank, i in order {
        guard total > target else { break }
        let col = columns[i]
        let sample = self.samples[i]
        let stride = sample.step(col, rank, high_variance)
        if stride > 0 {
          let take = (col.width - sample.minimum).min(stride * skip.max(1))
          col.width -= take
          total -= take.to_int64()
        }
      }
    }
  }
  for i in order {
    guard total < target else { break }
    let col = columns[i]
    if col.noextreme && col.width > 0 {
      let room = (self.samples[i].longest - col.width).max(0).to_int64()
      let add = room.min(target - total)
      col.width += add.to_int()
      total += add
    }
  }
  // A column that shrank to zero is hidden. An originally empty field
  // still owns its separator and participates in maxout distribution.
  let visible = order.filter(i => {
    columns[i].width > 0 ||
    (self.samples[i].longest == 0 && columns[i].minimum == 0)
  })
  if total < target && !visible.is_empty() {
    let extra = (target - total).to_int()
    if self.table.maxout {
      for rank, i in visible {
        columns[i].width += extra / visible.length() +
          (if rank < extra % visible.length() { 1 } else { 0 })
      }
    } else if columns.last() is Some(last) && !last.right && last.width > 0 {
      last.width += extra
    }
  }
  if visible.length() < columns.length() {
    let keep = Set::from_iter(visible.iter())
    for i = columns.length() - 1; i >= 0; i = i - 1 {
      if !keep.contains(i) {
        columns.remove(i) |> ignore
      }
    }
  }
}
