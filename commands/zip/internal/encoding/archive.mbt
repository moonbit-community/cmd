///|
pub struct StoredEntry {
  name : String
  original : Int32
  size : Int32
  packed : Int32
  compression : Compression
  text : Bool
  priv directory : Bool
  priv offset : Int32
  priv flags : Int32
  priv crc : UInt32
  priv dos_date : Int32
  priv dos_time : Int32
  priv extra : Bytes
  priv filename : Bytes
}

///|
pub(all) enum Compression {
  Stored
  Fallback
  Deflated
}

///|
priv enum Header {
  Local
  Central(Bytes)
}

///|
fn StoredEntry::write_header(
  self : StoredEntry,
  out : @buffer.Buffer,
  header : Header,
) -> Unit {
  let deferred = header is Local && (self.flags & 8) != 0
  match header {
    Local => out.write_uint_le(0x04034b50U)
    Central(_) => {
      out.write_uint_le(0x02014b50U)
      out.write_uint16_le(30U.to_uint16())
    }
  }
  out.write_uint16_le(
    (if self.compression is Deflated { 20 } else { 10 }).to_uint16(),
  )
  out.write_uint16_le(self.flags.to_uint16())
  out.write_uint16_le(
    (if self.compression is Deflated { 8 } else { 0 }).to_uint16(),
  )
  out.write_uint16_le(self.dos_time.to_uint16())
  out.write_uint16_le(self.dos_date.to_uint16())
  out.write_uint_le(if deferred { 0U } else { self.crc })
  out.write_uint_le(
    if deferred && self.compression is Deflated {
      0U
    } else {
      self.packed.reinterpret_as_uint()
    },
  )
  // Keep the local size consistent with the descriptor after text conversion.
  out.write_uint_le(self.size.reinterpret_as_uint())
  out.write_uint16_le(self.filename.length().to_uint16())
  out.write_uint16_le(self.extra.length().to_uint16())
  if header is Central(comment) {
    out.write_uint16_le(comment.length().to_uint16())
    out.write_uint16_le(0U.to_uint16())
    out.write_uint16_le((if self.text { 1 } else { 0 }).to_uint16())
    out.write_uint_le(if self.directory { 0x10U } else { 0U })
    out.write_uint_le(self.offset.reinterpret_as_uint())
  }
  out.write_bytesview(self.filename)
  out.write_bytesview(self.extra)
  if header is Central(comment) {
    out.write_bytesview(comment)
  }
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
  endings~ : LineEndings = Preserve,
  descriptors~ : Bool = false,
  zone? : @time_zone.Zone,
  comments? : async (ArrayView[StoredEntry]) -> (Array[Bytes], Bytes),
) -> (Bytes, Array[StoredEntry]) {
  let zone = match zone {
    Some(zone) => zone
    None => @time_zone.load(fallback_utc=true)
  }
  let compressor = @flate.Compressor(strategy=Standard(level~))
  let out = @buffer.Buffer()
  let result : Array[StoredEntry] = []
  let mut input_left = @archivefs.MAX_BYTES
  let mut payload_left = @archivefs.MAX_BYTES
  let mut archive_left = @archivefs.MAX_BYTES - 22
  for entry in entries {
    let filename = @utf8.encode(entry.name)
    guard filename.length() <= 65535 else {
      raise @archivefs.ArchiveError("archive member name too long")
    }
    let (raw, seconds) = if entry.directory {
      (b"", @fs.mtime(entry.source, follow_symlink=false).sec())
    } else {
      let file = @archivefs.open_regular(entry.source)
      defer file.close()
      (@archivefs.read_bounded(file, input_left), file.mtime().sec())
    }
    input_left -= raw.length()
    let attempted = level != 0 &&
      !raw.is_empty() &&
      !suffixes.any(s => entry.name.has_suffix(s))
    let kind = if attempted || !(endings is Preserve) {
      classify(raw)
    } else {
      Binary
    }
    let bytes = if kind is Text && !(endings is Preserve) {
      endings.translate(raw, payload_left)
    } else {
      raw
    }
    guard bytes.length() <= payload_left else {
      raise @archivefs.ArchiveError("uncompressed size limit exceeded")
    }
    payload_left -= bytes.length()
    let compressed = if attempted { compressor.compress(bytes) } else { bytes }
    let deferred = descriptors && !entry.directory
    let deflated = attempted &&
      (deferred || compressed.length() < bytes.length())
    let payload = if deflated { compressed } else { bytes }
    let (dos_date, dos_time) = @inputs.dos_timestamp(zone, seconds)
    let extra = if extra_times { timestamp_extra(seconds) } else { b"" }
    let space = 30 +
      46 +
      2 * (filename.length() + extra.length()) +
      payload.length() +
      (if deferred { 16 } else { 0 })
    guard space <= archive_left else {
      raise @archivefs.ArchiveError("archive size limit exceeded")
    }
    archive_left -= space
    let flags = (if entry.name.iter().any(ch => ch.to_int() > 127) {
        0x800
      } else {
        0
      }) |
      (if deferred { 8 } else { 0 }) |
      (if !deflated {
        0
      } else if level >= 8 {
        2
      } else if level <= 2 {
        4
      } else {
        0
      })
    let record : StoredEntry = {
      name: entry.name,
      filename,
      original: raw.length(),
      size: bytes.length(),
      packed: payload.length(),
      compression: if deflated {
        Deflated
      } else if attempted {
        Fallback
      } else {
        Stored
      },
      directory: entry.directory,
      offset: out.length(),
      flags,
      crc: @crc32.hash(bytes[:]),
      dos_date,
      dos_time,
      extra,
      text: attempted && !(kind is Binary),
    }
    record.write_header(out, Local)
    out.write_bytesview(payload)
    if deferred {
      out.write_uint_le(0x08074b50U)
      out.write_uint_le(record.crc)
      out.write_uint_le(record.packed.reinterpret_as_uint())
      out.write_uint_le(record.size.reinterpret_as_uint())
    }
    result.push(record)
  }
  let (notes, comment) = match comments {
    None => ([], b"")
    Some(read) => read(result)
  }
  let central_offset = out.length()
  for i, record in result {
    let note = notes.get(i).unwrap_or(b"")
    guard note.length() <= 65535 && note.length() <= archive_left else {
      raise @archivefs.ArchiveError("entry comment too long")
    }
    archive_left -= note.length()
    record.write_header(out, Central(note))
  }
  guard comment.length() <= 65535 && comment.length() <= archive_left else {
    raise @archivefs.ArchiveError("archive comment too long")
  }
  let central_size = out.length() - central_offset
  out.write_uint_le(0x06054b50U)
  out.write_uint_le(0U)
  out.write_uint16_le(entries.length().to_uint16())
  out.write_uint16_le(entries.length().to_uint16())
  out.write_uint_le(central_size.reinterpret_as_uint())
  out.write_uint_le(central_offset.reinterpret_as_uint())
  out.write_uint16_le(comment.length().to_uint16())
  out.write_bytesview(comment)
  (out.to_bytes(), result)
}
