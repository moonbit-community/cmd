///|
/// ncurses offsets extended names from the end of the capability values.
/// terminfo 0.1.0 expects offsets from the start of the combined string table.
fn decode(data : Bytes) -> @terminfo.Entry raise {
  guard data.length() >= 12 else {
    raise Failure::Failure("truncated terminal entry")
  }
  let word = fn(pos : Int32) {
    data[pos].to_int() | (data[pos + 1].to_int() << 8)
  }
  let align = fn(n : Int32) { (n + 1) & -2 }
  let width = if word(0) == 0x021e { 4 } else { 2 }
  let ext = align(
    align(12 + word(2) + word(4)) + width * word(6) + 2 * word(8) + word(10),
  )
  if ext + 10 > data.length() {
    return @terminfo.parse(data)
  }
  let bools = word(ext)
  let nums = word(ext + 2)
  let strs = word(ext + 4)
  let table_size = word(ext + 8)
  let offsets = align(ext + 10 + bools) + nums * width
  let names = offsets + 2 * strs
  let name_count = bools + nums + strs
  let table = names + 2 * name_count
  guard table + table_size <= data.length() else {
    raise Failure::Failure("truncated extended terminal data")
  }
  // Offsets can repeat or appear out of order. The last value to end is
  // the one with the greatest start, even when two values share a suffix.
  let mut last = -1
  for pos = offsets; pos < names; pos = pos + 2 {
    let offset = word(pos)
    if offset < 0xfffe {
      last = last.max(offset)
    }
  }
  let base = if last < 0 {
    0
  } else {
    guard last < table_size else {
      raise Failure::Failure("invalid extended capability offset")
    }
    guard data[table + last:table + table_size].find(b"\x00") is Some(length) else {
      raise Failure::Failure("unterminated extended capability")
    }
    last + length + 1
  }
  let fixed = data.to_fixedarray()
  for pos = names; pos < table; pos = pos + 2 {
    let absolute = base + word(pos)
    guard absolute < table_size && absolute <= 32767 else {
      raise Failure::Failure("invalid extended capability name offset")
    }
    fixed[pos] = absolute.to_byte()
    fixed[pos + 1] = (absolute >> 8).to_byte()
  }
  @terminfo.parse(Bytes::from_array(fixed[:]))
}
