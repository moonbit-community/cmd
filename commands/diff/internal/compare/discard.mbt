///|
#derive(Eq)
priv enum LineMatch {
  Keep
  Unmatched
  Repeated
}

///|
// Repeated lines are weak anchors inside otherwise unmatched regions. Keep
// stable borders and dense repeated runs while discarding sparse interior
// repetitions, as the default diffutils comparison does before Myers search.
fn discarded_lines(
  keys : Array[Int32],
  other_counts : Array[Int32],
) -> Array[Bool] {
  let length = keys.length()
  let mut scale = length
  let mut threshold = 5
  while scale >= 256 {
    scale = scale >> 2
    threshold = threshold << 1
  }
  let state : Array[LineMatch] = Array::makei(length, i => {
    let matches = other_counts[keys[i]]
    if matches == 0 {
      Unmatched
    } else if matches > threshold {
      Repeated
    } else {
      Keep
    }
  })
  let mut cursor = 0
  while cursor < length {
    if state[cursor] != Unmatched {
      if state[cursor] == Repeated {
        state[cursor] = Keep
      }
      cursor += 1
      continue
    }
    let begin = cursor
    while cursor < length && state[cursor] != Keep {
      cursor += 1
    }
    let finish = cursor
    let mut end = finish
    while end > begin && state[end - 1] == Repeated {
      end -= 1
      state[end] = Keep
    }
    let width = end - begin
    let mut repeated = 0
    for i in begin..<end {
      if state[i] == Repeated {
        repeated += 1
      }
    }
    if repeated > width >> 2 {
      for i in begin..<end {
        if state[i] == Repeated {
          state[i] = Keep
        }
      }
      continue
    }
    let mut minimum = 2
    let mut exponent = width
    while exponent >= 16 {
      exponent = exponent >> 2
      minimum = (minimum - 1) * 2 + 1
    }
    let mut run = begin
    while run < end {
      if state[run] != Repeated {
        run += 1
        continue
      }
      let start = run
      while run < end && state[run] == Repeated {
        run += 1
      }
      if run - start >= minimum {
        for i in start..<run {
          state[i] = Keep
        }
      }
    }
    for reverse in [false, true] {
      let mut solid = 0
      for step in 0..<width {
        let i = if reverse { end - step - 1 } else { begin + step }
        if step >= 8 && state[i] == Unmatched {
          break
        }
        match state[i] {
          Repeated => {
            state[i] = Keep
            solid = 0
          }
          Unmatched => solid += 1
          Keep => solid = 0
        }
        if solid == 3 {
          break
        }
      }
    }
  }
  state.map(kind => kind != Keep)
}
