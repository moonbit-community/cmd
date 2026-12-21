///|
pub(all) enum Format {
  NamesOnly
  Names
  Summary
  Short
  Medium
  Long
}

///|
pub(all) struct ZipInfo {
  format : Format
  header : Bool
  totals : Bool
  comment : Bool
  decimal : Bool
  insensitive : Bool
}

///|
fn host_label(os : Int32) -> String {
  match os {
    0..<=19 =>
      [
        "fat", "ami", "vms", "unx", "cms", "atr", "hpf", "mac", "zzz", "cpm", "t20",
        "ntf", "qds", "aco", "vft", "mvs", "be ", "nsk", "ths", "osx",
      ][os]
    30 => "ath"
    _ => "???"
  }
}

///|
fn attributes(entry : @zip.DirectoryEntry) -> String {
  let flags = entry.external_attributes().reinterpret_as_int()
  let os = entry.creator_system()
  let mode = flags >> 16
  let directory = (flags & 16) != 0
  let writable = (flags & 1) == 0
  // Some FAT creators also record Unix permissions in the upper word.
  let dos_owner = 0o400 |
    (if writable { 0o200 } else { 0 }) |
    (if directory { 0o100 } else { 0 })
  if os is (4 | 6 | 11 | 13 | 15) || (os == 0 && (mode & 0o700) != dos_owner) {
    let executable = directory ||
      (match entry.name().rev_split_once(".") {
        Some((_, ext)) =>
          ext.to_lower() is ("exe" | "com" | "bat" | "cmd" | "btm")
        None => false
      })
    return (if (flags & 8) != 0 { "V" } else if directory { "d" } else { "-" }) +
      "r" +
      (if writable { "w" } else { "-" }) +
      (if executable { "x" } else { "-" }) +
      (if (flags & 32) != 0 { "a" } else { "-" }) +
      (if (flags & 2) != 0 { "h" } else { "-" }) +
      (if (flags & 4) != 0 { "s" } else { "-" })
  }
  let out = StringBuilder()
  out.write_char(
    match (mode >> 12) & 15 {
      1 => 'p'
      2 => 'c'
      4 => 'd'
      6 => 'b'
      8 => '-'
      10 => 'l'
      12 => 's'
      _ => '?'
    },
  )
  for group in 0..<3 {
    let bits = mode >> (6 - group * 3)
    out.write_char(if (bits & 4) != 0 { 'r' } else { '-' })
    out.write_char(if (bits & 2) != 0 { 'w' } else { '-' })
    out.write_char(
      match ((bits & 1) != 0, (mode & (0o4000 >> group)) != 0) {
        (true, true) => if group == 2 { 't' } else { 's' }
        (false, true) => if group == 2 { 'T' } else { 'S' }
        (true, false) => 'x'
        _ => '-'
      },
    )
  }
  out.to_string()
}

///|
fn method_code(id : Int32, flags : UInt32) -> String {
  match id {
    0 => "stor"
    1 => "shrk"
    2..<=5 => "re:" + (id - 1).to_string()
    6 =>
      "i" +
      (if (flags & 2) == 0 { "4" } else { "8" }) +
      ":" +
      (if (flags & 4) == 0 { "2" } else { "3" })
    7 => "tokn"
    8 | 9 => (if id == 8 { "def" } else { "d64" }) + deflate_level(flags)
    10 => "dcli"
    12 => "bzp2"
    14 => "lzma"
    18 => "ters"
    19 => "lz77"
    97 => "wavp"
    98 => "ppmd"
    _ => "u" + id.to_string().pad_start(3, '0')
  }
}

///|
fn info_row(
  entry : @zip.DirectoryEntry,
  detail : Detail,
  format : Format,
  stamp : String,
) -> String {
  let os = entry.creator_system()
  let extra = detail.extra ||
    (os is (3 | 6 | 11) && (entry.external_attributes() & 0x8000) != 0)
  let kind = match (entry.is_encrypted(), detail.text) {
    (true, true) => "T"
    (true, false) => "B"
    (false, true) => "t"
    (false, false) => "b"
  }
  let marker = match (extra, (detail.flags & 8) != 0) {
    (true, true) => "X"
    (true, false) => "x"
    (false, true) => "l"
    _ => "-"
  }
  let size = entry.uncompressed_size()
  let column = match format {
    Long => " " + entry.compressed_size().to_string().pad_start(8, ' ')
    Medium =>
      ((ratio_tenths(size, payload_size(entry)) + 5L) / 10L)
      .to_string()
      .pad_start(3, ' ') +
      "%"
    _ => ""
  }
  let version = detail.version
  attributes(entry).pad_end(12, ' ') +
  "\{version/10}.\{version%10} " +
  host_label(os) +
  " " +
  size.to_string().pad_start(8, ' ') +
  " " +
  kind +
  marker +
  column +
  " " +
  method_code(entry.method_id(), detail.flags) +
  " " +
  stamp +
  " " +
  display_name(entry.name()) +
  "\n"
}

///|
pub async fn ZipInfo::print(
  self : ZipInfo,
  archive : String,
  directory : @zip.Directory,
  selected : ArrayView[Int32],
  size : Int32,
  read : async (Int32, Int32) -> BytesView,
) -> Unit {
  let entries = directory.entries()
  if self.header {
    @stdio.stdout.text.write("Archive:  \{archive}\n")
  }
  if self.comment {
    print_comment(directory.comment())
  }
  if self.header {
    @stdio.stdout.text.write(
      "Zip file size: \{size} bytes, number of entries: \{entries.length()}\n",
    )
  }
  if entries.is_empty() {
    @stdio.stdout.text.write("Empty zipfile.\n")
    return
  }
  let details = match self.format {
    Short | Medium | Long => directory_details(size, directory, read)
    _ => []
  }
  let clock : Clock = { zone: None, }
  let mut total = 0UL
  let mut compressed = 0UL
  for i in selected {
    let entry = entries[i]
    match self.format {
      Summary => ()
      NamesOnly | Names =>
        @stdio.stdout.text.write(display_name(entry.name()) + "\n")
      Short | Medium | Long => {
        let stamp = clock.timestamp(
          entry,
          details[i],
          if self.decimal {
            Decimal
          } else {
            Calendar
          },
        )
        @stdio.stdout.text.write(
          info_row(entry, details[i], self.format, stamp),
        )
      }
    }
    total += entry.uncompressed_size()
    compressed += payload_size(entry)
  }
  if self.totals {
    let count = selected.length()
    let unit = if count == 1 { "file" } else { "files" }
    let ratio = ratio_tenths(total, compressed)
    let sign = if ratio < 0L { "-" } else { "" }
    let n = ratio.abs()
    @stdio.stdout.text.write(
      "\{count} \{unit}, \{total} bytes uncompressed, \{compressed} bytes compressed:  \{sign}\{n/10L}.\{n%10L}%\n",
    )
  }
}
