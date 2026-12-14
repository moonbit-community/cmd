///|
pub struct Detail {
  version : Int32
  text : Bool
  extra : Bool
  flags : UInt32
  modified : Int64?
  comment : BytesView
}

///|
fn unix_mtime(extra : BytesView, dos_date : Int32) -> Int64? {
  let mut modern = false
  let mut modified : UInt32? = None
  for fields = extra; fields is [u16le(tag), u16le(length), .. rest]; {
    let n = length.reinterpret_as_int()
    guard n <= rest.length() else { break }
    match tag {
      0x5455 => {
        modern = true
        modified = match rest[:n] {
          [flags, u32le(time), ..] if (flags & b'\x01') != b'\x00' => Some(time)
          _ => None
        }
      }
      0x7855 | 0x7875 if !modern => {
        modern = true
        modified = None
      }
      0x5855 | 0x000d if !modern =>
        if rest[:n] is [u32le(_), u32le(time), ..] {
          modified = Some(time)
        }
      _ => ()
    }
    continue rest[n:]
  }
  // The pinned 64-bit UnZip uses a high-bit Unix time only when the DOS
  // date also places it on or after January 18, 2038.
  match modified {
    Some(time) if time < 0x80000000U || dos_date >= 0x7432 =>
      Some(time.to_uint64().reinterpret_as_int64())
    _ => None
  }
}

///|
pub async fn directory_details(
  size : Int32,
  directory : @zip.Directory,
  read : async (Int32, Int32) -> BytesView,
) -> Array[Detail] {
  // The codec validates the directory. Read its remaining central fields
  // here because DirectoryEntry exposes only part of each header.
  let end = size - 22 - directory.comment().length()
  let footer = read(end, 22)
  guard footer[12:] is [u32le(n), u32le(start), ..] else {
    raise @archivefs.ArchiveError("invalid ZIP end record")
  }
  let (offset, length) = if start.to_uint64() + n.to_uint64() == end.to_uint64() {
    (start.to_uint64(), n.to_uint64())
  } else {
    let locator = read(end - 20, 20)
    guard locator is [u32le(0x07064b50), u32le(_), u64le(record), ..] &&
      record <= end.to_uint64() else {
      raise @archivefs.ArchiveError("invalid ZIP64 locator")
    }
    let header = read(record.to_int(), 56)
    guard header[40:] is [u64le(length), u64le(offset)] else {
      raise @archivefs.ArchiveError("invalid ZIP64 end record")
    }
    (offset, length)
  }
  guard offset <= end.to_uint64() && length <= end.to_uint64() - offset else {
    raise @archivefs.ArchiveError("invalid ZIP directory bounds")
  }
  let raw = read(offset.to_int(), length.to_int())
  let result = []
  for records = raw; result.length() < directory.entries().length(); {
    guard records.length() >= 46 &&
      records[:4] == b"PK\x01\x02" &&
      records[8:] is [u16le(flags), ..] &&
      records[28:] is [u16le(name), u16le(extra), u16le(comment), ..] else {
      raise @archivefs.ArchiveError("invalid ZIP directory entry")
    }
    let start = 46 + name.reinterpret_as_int()
    let text = start + extra.reinterpret_as_int()
    let next = text + comment.reinterpret_as_int()
    guard next <= records.length() else {
      raise @archivefs.ArchiveError("truncated ZIP directory entry")
    }
    result.push({
      version: records[4].to_int(),
      text: (records[36] & b'\x01') != b'\x00',
      extra: extra != 0,
      flags,
      modified: unix_mtime(
        records[start:text],
        directory.entries()[result.length()].dos_date(),
      ),
      comment: records[text:next],
    })
    continue records[next:]
  }
  result
}
