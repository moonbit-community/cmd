///|
pub fn UnitSize::format(
  self : UnitSize,
  value : UInt64,
  inodes~ : Bool,
) -> String {
  let base = match self {
    Human => 1024UL
    Si => 1000UL
    Fixed(unit) =>
      return (if inodes { value } else { blocks(value, unit) }).to_string()
    Labelled(unit, label) =>
      return if inodes {
        value.to_string() + (if label.has_suffix("B") { "B" } else { "" })
      } else {
        blocks(value, unit).to_string() + label
      }
  }
  if value < base {
    return value.to_string()
  }
  let mut unit = base
  let mut power = 1
  while blocks(value, unit) >= base {
    unit *= base
    power += 1
  }
  let suffix = if power == 1 && base == 1000UL {
    "k"
  } else {
    " KMGTPE"[power:power + 1].to_owned()
  }
  if value / unit < 10UL {
    let rounded = value / unit * 10UL + blocks(value % unit * 10UL, unit)
    if rounded < 100UL {
      return "\{rounded / 10UL}.\{rounded % 10UL}\{suffix}"
    }
  }
  blocks(value, unit).to_string() + suffix
}

///|
fn blocks(value : UInt64, unit : UInt64) -> UInt64 {
  value / unit + (if value % unit == 0UL { 0UL } else { 1UL })
}
