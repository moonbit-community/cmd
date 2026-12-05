///|
pub(all) enum Scale {
  Fixed(divisor~ : Int64)
  Human(decimal~ : Bool)
}

///|
fn Scale::format(self : Scale, kib : Int64) -> String {
  let bytes = kib * 1024L
  match self {
    Fixed(divisor~) => (bytes / divisor).to_string()
    Human(decimal~) => {
      let raw = bytes.to_string() + "B"
      if raw.length() <= 4 {
        return raw
      }
      let base = if decimal { 1000.0 } else { 1024.0 }
      let width = if decimal { 4 } else { 5 }
      let mut divisor = 1.0
      let mut whole = raw
      for prefix in ['K', 'M', 'G', 'T', 'P'] {
        divisor *= base
        let scaled = bytes.to_double() / divisor
        let suffix = prefix.to_string() + (if decimal { "" } else { "i" })
        // procps formats its one-decimal alternative after conversion to float.
        // Only nonnegative, single-digit whole parts can fit the column.
        if scaled >= 0.0 && scaled < 10.0 {
          let ten = @float.Float::from_double(scaled).to_double() * 10.0
          let floor = ten.to_int()
          let fraction = ten - floor.to_double()
          let rounded = if fraction > 0.5 || (fraction == 0.5 && floor % 2 == 1) {
            floor + 1
          } else {
            floor
          }
          if rounded < 100 {
            return (rounded / 10).to_string() +
              "." +
              (rounded % 10).to_string() +
              suffix
          }
        }
        whole = scaled.to_int64().to_string() + suffix
        if whole.length() <= width {
          break
        }
      }
      whole
    }
  }
}
