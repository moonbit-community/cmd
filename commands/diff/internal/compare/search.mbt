///|
priv struct SearchRange {
  first_a : Int32
  last_a : Int32
  first_b : Int32
  last_b : Int32
}

///|
priv enum SearchDirection {
  Forward
  Backward
}

///|
priv enum Split {
  Shortest(Int32, Int32)
  From(SearchDirection, Int32, Int32)
}

///|
priv struct Search {
  left : Array[Int32]
  right : Array[Int32]
  forward : Array[Int32]
  backward : Array[Int32]
  offset : Int32
  cost_limit : Int32
  speed_large_files : Bool
}

///|
fn Search::new(
  left : Array[Int32],
  right : Array[Int32],
  speed_large_files~ : Bool,
) -> Search {
  let diagonals = left.length() + right.length() + 3
  let exponent = (31 - diagonals.clz()) / 2 + 1
  {
    left,
    right,
    forward: Array::make(diagonals, 0),
    backward: Array::make(diagonals, 0),
    offset: right.length() + 1,
    cost_limit: (1 << exponent).max(4096),
    speed_large_files,
  }
}

///|
const SNAKE_LIMIT : Int32 = 20

///|
/// Prefer a frontier that covered many records for its edit cost and ends in
/// a run of at least twenty matching records. The opposite half remains open.
fn Search::long_match(
  self : Search,
  range : SearchRange,
  direction : SearchDirection,
  low : Int32,
  high : Int32,
  cost : Int32,
) -> Split? {
  let (frontier, center) = match direction {
    Forward => (self.forward, range.first_a - range.first_b)
    Backward => (self.backward, range.last_a - range.last_b)
  }
  let mut best = 0
  let mut result = None
  for diagonal = high; diagonal >= low; diagonal = diagonal - 2 {
    let x = frontier[diagonal + self.offset]
    let y = x - diagonal
    let (travel, start_x, start_y) = match direction {
      Forward => {
        guard x >= range.first_a + SNAKE_LIMIT &&
          x < range.last_a &&
          y >= range.first_b + SNAKE_LIMIT &&
          y < range.last_b else {
          continue
        }
        (
          x - range.first_a + (y - range.first_b),
          x - SNAKE_LIMIT,
          y - SNAKE_LIMIT,
        )
      }
      Backward => {
        guard x > range.first_a &&
          x <= range.last_a - SNAKE_LIMIT &&
          y > range.first_b &&
          y <= range.last_b - SNAKE_LIMIT else {
          continue
        }
        (range.last_a - x + (range.last_b - y), x, y)
      }
    }
    let steps = cost.to_int64() + (diagonal - center).abs().to_int64()
    guard travel > best && travel.to_int64() > 12 * steps else { continue }
    let matched = for k in 0..<SNAKE_LIMIT {
      if self.left[start_x + k] != self.right[start_y + k] {
        break false
      }
    } nobreak {
      true
    }
    if matched {
      best = travel
      result = Some(From(direction, x, y))
    }
  }
  result
}

///|
/// Clip frontier points to this partition before measuring the distance they
/// covered. A tie chooses the backward frontier, as in GNU diffutils.
fn Search::cost_split(
  self : Search,
  range : SearchRange,
  forward_low : Int32,
  forward_high : Int32,
  backward_low : Int32,
  backward_high : Int32,
) -> Split {
  let mut forward_score = -1
  let mut forward_x = 0
  for d = forward_high; d >= forward_low; d = d - 2 {
    let x = self.forward[d + self.offset].min(range.last_a)
    let y = (x - d).min(range.last_b)
    let x = y + d
    if x + y > forward_score {
      forward_score = x + y
      forward_x = x
    }
  }
  let mut backward_score = @int.MAX_VALUE
  let mut backward_x = 0
  for d = backward_high; d >= backward_low; d = d - 2 {
    let x = self.backward[d + self.offset].max(range.first_a)
    let y = (x - d).max(range.first_b)
    let x = y + d
    if x + y < backward_score {
      backward_score = x + y
      backward_x = x
    }
  }
  if range.last_a + range.last_b - backward_score <
    forward_score - range.first_a - range.first_b {
    From(Forward, forward_x, forward_score - forward_x)
  } else {
    From(Backward, backward_x, backward_score - backward_x)
  }
}

///|
/// Bidirectional Myers search uses the same two frontier arrays for every
/// partition. A true intersection proves both halves shortest.
fn Search::middle(self : Search, range : SearchRange, minimal : Bool) -> Split {
  let { first_a, last_a, first_b, last_b, } = range
  let { left: a, right: b, forward, backward, offset, .. } = self
  let low = first_a - last_b
  let high = last_a - first_b
  let mut fl = first_a - first_b
  let mut fh = fl
  let mut bl = last_a - last_b
  let mut bh = bl
  let odd = ((fl - bl) & 1) != 0
  forward[fl + offset] = first_a
  backward[bl + offset] = last_a
  for cost = 1; ; cost = cost + 1 {
    let mut long_run = false
    if fl > low {
      fl -= 1
      forward[fl - 1 + offset] = -1
    } else {
      fl += 1
    }
    if fh < high {
      fh += 1
      forward[fh + 1 + offset] = -1
    } else {
      fh -= 1
    }
    for diagonal = fh; diagonal >= fl; diagonal = diagonal - 2 {
      let before = forward[diagonal - 1 + offset]
      let after = forward[diagonal + 1 + offset]
      let start = if before < after { after } else { before + 1 }
      let mut x = start
      let mut y = x - diagonal
      while x < last_a && y < last_b && a[x] == b[y] {
        x += 1
        y += 1
      }
      forward[diagonal + offset] = x
      if odd &&
        diagonal >= bl &&
        diagonal <= bh &&
        backward[diagonal + offset] <= x {
        return Shortest(x, y)
      }
      long_run = long_run || x - start > SNAKE_LIMIT
    }
    if bl > low {
      bl -= 1
      backward[bl - 1 + offset] = @int.MAX_VALUE
    } else {
      bl += 1
    }
    if bh < high {
      bh += 1
      backward[bh + 1 + offset] = @int.MAX_VALUE
    } else {
      bh -= 1
    }
    for diagonal = bh; diagonal >= bl; diagonal = diagonal - 2 {
      let before = backward[diagonal - 1 + offset]
      let after = backward[diagonal + 1 + offset]
      let start = if before < after { before } else { after - 1 }
      let mut x = start
      let mut y = x - diagonal
      while x > first_a && y > first_b && a[x - 1] == b[y - 1] {
        x -= 1
        y -= 1
      }
      backward[diagonal + offset] = x
      if !odd &&
        diagonal >= fl &&
        diagonal <= fh &&
        x <= forward[diagonal + offset] {
        return Shortest(x, y)
      }
      long_run = long_run || start - x > SNAKE_LIMIT
    }
    if minimal {
      continue
    }
    if cost > 200 && self.speed_large_files && long_run {
      if self.long_match(range, Forward, fl, fh, cost) is Some(split) {
        return split
      }
      if self.long_match(range, Backward, bl, bh, cost) is Some(split) {
        return split
      }
    }
    if cost >= self.cost_limit {
      return self.cost_split(range, fl, fh, bl, bh)
    }
  }
}
