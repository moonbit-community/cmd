///|
// COFF stores long section names as decimal offsets into the string table.
// The debug prefixes used by the PE reader fit in its first 17 bytes.
async fn coff_name_prefix(
  file : @fs.File,
  size : Int64,
  strings : Int64,
  field : BytesView,
) -> BytesView {
  guard field[0] == b'/' && strings > 0 && fits(size, strings, 4L) else {
    return field
  }
  let mut index = 0L
  for i in 1..<field.length() {
    if field[i] == 0 {
      break
    }
    guard field[i] is (b'0'..<=b'9') else { return field }
    index = index * 10L + field[i].to_int64() - 48L
  }
  let length = file
    .at(strings)
    .read_exactly(4)
    .unsafe_read_uint32_le(0)
    .to_int64()
  guard index >= 4 && index < length && fits(size, strings, length) else {
    return field
  }
  file.at(strings + index).read_exactly((length - index).min(17L).to_int())[:]
}

///|
async fn coff_sections(
  file : @fs.File,
  size : Int64,
  header : Bytes,
) -> Array[Section] {
  let image = header[:2] == b"MZ"
  let (coff, start) = if image {
    guard header.length() >= 64 else { return [] }
    let sig = header.unsafe_read_uint32_le(60).to_int64()
    guard fits(size, sig, 24L) else { return [] }
    let view = file.at(sig)
    guard view.read_exactly(4) == b"PE\x00\x00" else { return [] }
    (view.read_exactly(20), sig + 4L)
  } else {
    guard header.length() >= 20 else { return [] }
    (header, 0L)
  }
  let machine = coff.unsafe_read_uint16_le(0).to_int()
  guard machine == 0x8664 || (image && machine == 0x14c) else { return [] }
  let count = coff.unsafe_read_uint16_le(2).to_int()
  let table = start + 20L + coff.unsafe_read_uint16_le(16).to_int64()
  guard fits(size, table, count.to_int64() * 40L) else { return [] }
  let view = file.at(table)
  let sections = []
  let symbols = coff.unsafe_read_uint32_le(8).to_int64()
  let strings = if symbols == 0 {
    0L
  } else {
    symbols + coff.unsafe_read_uint32_le(12).to_int64() * 18L
  }
  for _ in 0..<count {
    let entry = view.read_exactly(40)
    let flags = entry.unsafe_read_uint32_le(36)
    if (flags & 0x20U) == 0U {
      if (flags & 0x40U) == 0U {
        continue
      }
      let name = coff_name_prefix(file, size, strings, entry[:8])
      if [
          b".debug", b".zdebug", b".stab", b".gnu.linkonce.wi.", b".gnu.linkonce.wt.",
          b".gnu_debuglink", b".gnu_debugaltlink",
        ].any(prefix => name.has_prefix(prefix)) {
        continue
      }
    }
    let offset = entry.unsafe_read_uint32_le(20).to_int64()
    let raw = entry.unsafe_read_uint32_le(16).to_int64()
    let virtual_size = entry.unsafe_read_uint32_le(8).to_int64()
    let length = if image && virtual_size > 0 {
      raw.min(virtual_size)
    } else {
      raw
    }
    if offset > 0 && length > 0 && fits(size, offset, length) {
      sections.push(FileRange(offset, length))
    }
  }
  sections
}
