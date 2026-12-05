///|
priv struct ElfLayout {
  wide : Bool
  little : Bool
}

///|
fn ElfLayout::half(layout : ElfLayout, bytes : Bytes, at : Int32) -> Int32 {
  if layout.little {
    bytes.unsafe_read_uint16_le(at).to_int()
  } else {
    bytes.unsafe_read_uint16_be(at).to_int()
  }
}

///|
fn ElfLayout::word(layout : ElfLayout, bytes : Bytes, at : Int32) -> Int64 {
  if layout.little {
    bytes.unsafe_read_uint32_le(at).to_int64()
  } else {
    bytes.unsafe_read_uint32_be(at).to_int64()
  }
}

///|
fn ElfLayout::address(layout : ElfLayout, bytes : Bytes, at : Int32) -> Int64 {
  if !layout.wide {
    layout.word(bytes, at)
  } else if layout.little {
    bytes.unsafe_read_uint64_le(at).reinterpret_as_int64()
  } else {
    bytes.unsafe_read_uint64_be(at).reinterpret_as_int64()
  }
}

///|
async fn elf_name(file : @fs.File, offset : Int64, limit : Int64) -> String {
  let view = file.at(offset)
  let buffer = @buffer.Buffer()
  let mut remaining = limit
  while remaining > 0 && view.peek() is Some(bytes) {
    let chunk = bytes[:remaining.min(bytes.length().to_int64()).to_int()]
    if chunk.find(b"\x00") is Some(end) {
      buffer.write_bytesview(chunk[:end])
      break
    }
    buffer.write_bytesview(chunk)
    view.drop_exactly(chunk.length())
    remaining -= chunk.length().to_int64()
  }
  @utf8.decode_lossy(buffer.to_bytes(), ignore_bom=false)
}

///|
async fn elf_sections(
  file : @fs.File,
  size : Int64,
  header : Bytes,
  path : String,
  report : async (String) -> Unit,
) -> Array[Section] {
  guard header.length() >= 52 &&
    header[4] is (1 | 2) &&
    header[5] is (1 | 2) &&
    header[6] == 1 else {
    return []
  }
  let wide = header[4] == 2
  let layout : ElfLayout = { wide, little: header[5] == 1, }
  let (header_size, entry_size, shoff, shentsize) = if wide {
    (64, 64, 40, 58)
  } else {
    (52, 40, 32, 46)
  }
  guard header.length() >= header_size && layout.half(header, 16) != 4 else {
    return []
  }
  let table = layout.address(header, shoff)
  let mut count = layout.half(header, shentsize + 2)
  guard table >= header_size.to_int64() &&
    fits(size, table, entry_size.to_int64()) &&
    (count == 0 || layout.half(header, shentsize) == entry_size) else {
    return []
  }
  let view = file.at(table)
  let zero = view.read_exactly(entry_size)
  if count == 0 {
    let actual = layout.address(zero, if wide { 32 } else { 20 })
    guard actual > 0 && actual < 0xff00L else { return [] }
    count = actual.to_int()
  }
  guard fits(size, table, count.to_int64() * entry_size.to_int64()) else {
    return []
  }
  let machine = layout.half(header, 18)
  let sections = []
  let invalid : Array[(Int64, Int64)] = []
  let name_index = match layout.half(header, shentsize + 4) {
    0xffff => layout.word(zero, if wide { 40 } else { 24 })
    i => i.to_int64()
  }
  let mut names : (Int64, Int64)? = None
  let mut warned = false
  for index in 1..<count {
    let entry = view.read_exactly(entry_size)
    let kind = layout.word(entry, 4)
    let flags = layout.address(entry, 8)
    let link = layout.word(entry, if wide { 40 } else { 24 })
    let info = layout.word(entry, if wide { 44 } else { 28 })
    let offset = layout.address(entry, if wide { 24 } else { 16 })
    let length = layout.address(entry, if wide { 32 } else { 20 })
    let readable = fits(size, offset, length)
    if kind != 8L && !readable && !warned {
      report("warning: \{path} has a section extending past end of file")
      warned = true
    }
    if name_index == index.to_int64() && kind == 3L {
      names = Some((offset, length))
    }
    // The Intel backends accept Solaris SHN_BEFORE and SHN_AFTER links.
    if (
        link >= count.to_int64() &&
        !(machine is (3 | 6 | 62) && link is (0xff00L | 0xff01L))
      ) ||
      (((flags & 64L) != 0L || kind is (4L | 9L)) && info >= count.to_int64()) {
      return []
    }
    // NOBITS occupies memory but has no bytes in the object file.
    if (flags & 2L) == 0L || kind is (0L | 8L) {
      continue
    }
    if length != 0L {
      if readable {
        sections.push(FileRange(offset, length))
      } else {
        invalid.push((layout.word(entry, 0), length))
      }
    }
  }
  guard names is Some((name_offset, name_length)) else {
    if !warned {
      report("warning: \{path} has a corrupt string table index")
    }
    return []
  }
  for (index, length) in invalid {
    let name = if fits(size, name_offset, name_length) && index < name_length {
      elf_name(file, name_offset + index, name_length - index)
    } else {
      "<corrupt>"
    }
    truncated_section(path, name, length, report)
  }
  sections
}
