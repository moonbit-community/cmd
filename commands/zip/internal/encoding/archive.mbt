///|
pub(all) struct StoredEntry {
  name : String
  size : Int32
  packed : Int32
  deflated : Bool
}

///|
pub fn StoredEntry::progress(self : StoredEntry) -> String {
  let size = self.size.to_int64()
  let percent = if size == 0L {
    0L
  } else {
    (100L * (size - self.packed.to_int64()) + size / 2L) / size
  }
  "  adding: " +
  self.name +
  (if self.deflated { " (deflated " } else { " (stored " }) +
  percent.to_string() +
  "%)\n"
}

///|
fn timestamp_extra(seconds : Int64) -> Bytes {
  if seconds < -2147483648L || seconds > 4294967295L {
    return b""
  }
  let extra = @buffer.Buffer()
  extra.write_bytesview(b"UT\x05\x00\x01")
  extra.write_uint_le(seconds.to_int().reinterpret_as_uint())
  extra.to_bytes()
}

///|
pub async fn create(
  entries : ArrayView[@inputs.Entry],
  level~ : Int32,
  suffixes~ : ArrayView[String],
  extra_times~ : Bool,
) -> (Bytes, Array[StoredEntry]) {
  let zone = @time_zone.load(fallback_utc=true)
  let compressor = @flate.Compressor(strategy=Standard(level~))
  let local_records = @buffer.Buffer()
  let central = @buffer.Buffer()
  let result = []
  let mut remaining = @archivefs.MAX_BYTES
  for entry in entries {
    let name = @utf8.encode(entry.name)
    guard name.length() <= 65535 else {
      raise @archivefs.ArchiveError("archive member name too long")
    }
    let (bytes, seconds) = if entry.directory {
      (b"", @fs.mtime(entry.source, follow_symlink=false).sec())
    } else {
      let file = @archivefs.open_regular(entry.source)
      defer file.close()
      (@archivefs.read_bounded(file, remaining), file.mtime().sec())
    }
    remaining -= bytes.length()
    let compressed = if level == 0 ||
      bytes.is_empty() ||
      suffixes.any(s => entry.name.has_suffix(s)) {
      bytes
    } else {
      compressor.compress(bytes)
    }
    let deflated = compressed.length() < bytes.length()
    let payload = if deflated { compressed } else { bytes }
    let date = zone.at_unix(seconds + (seconds & 1L))
    let (dos_date, dos_time) = if date.year() < 1980 {
      (33, 0)
    } else if date.year() > 2107 {
      (0xff9f, 0xbf7d)
    } else {
      (
        ((date.year() - 1980) << 9) | (date.month() << 5) | date.day(),
        (date.hour() << 11) | (date.minute() << 5) | (date.second() / 2),
      )
    }
    let extra = if extra_times { timestamp_extra(seconds) } else { b"" }
    let offset = local_records.length()
    let space = 30 +
      46 +
      2 * (name.length() + extra.length()) +
      payload.length()
    guard space <= @archivefs.MAX_BYTES - 22 - offset - central.length() else {
      raise @archivefs.ArchiveError("archive size limit exceeded")
    }
    let flags = (if entry.name.iter().any(ch => ch.to_int() > 127) {
        0x800
      } else {
        0
      }) |
      (if !deflated {
        0
      } else if level >= 8 {
        2
      } else if level <= 2 {
        4
      } else {
        0
      })
    let crc = @crc32.hash(bytes[:])
    local_records.write_uint_le(0x04034b50U)
    central.write_uint_le(0x02014b50U)
    central.write_uint16_le(30U.to_uint16())
    for record in [local_records, central] {
      record.write_uint16_le((if deflated { 20 } else { 10 }).to_uint16())
      record.write_uint16_le(flags.to_uint16())
      record.write_uint16_le((if deflated { 8 } else { 0 }).to_uint16())
      record.write_uint16_le(dos_time.to_uint16())
      record.write_uint16_le(dos_date.to_uint16())
      record.write_uint_le(crc)
      record.write_uint_le(payload.length().reinterpret_as_uint())
      record.write_uint_le(bytes.length().reinterpret_as_uint())
      record.write_uint16_le(name.length().to_uint16())
      record.write_uint16_le(extra.length().to_uint16())
    }
    central.write_bytesview(b"\x00\x00\x00\x00\x00\x00")
    central.write_uint_le(if entry.directory { 0x10U } else { 0U })
    central.write_uint_le(offset.reinterpret_as_uint())
    for record in [local_records, central] {
      record.write_bytesview(name)
      record.write_bytesview(extra)
    }
    local_records.write_bytesview(payload)
    result.push({
      name: entry.name,
      size: bytes.length(),
      packed: payload.length(),
      deflated,
    })
  }
  let central_offset = local_records.length()
  local_records.write_bytesview(central.to_bytes())
  local_records.write_uint_le(0x06054b50U)
  local_records.write_uint_le(0U)
  local_records.write_uint16_le(entries.length().to_uint16())
  local_records.write_uint16_le(entries.length().to_uint16())
  local_records.write_uint_le(central.length().reinterpret_as_uint())
  local_records.write_uint_le(central_offset.reinterpret_as_uint())
  local_records.write_uint16_le(0U.to_uint16())
  (local_records.to_bytes(), result)
}
