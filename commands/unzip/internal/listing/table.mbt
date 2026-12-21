///|
pub(all) enum NameCase {
  Original
  Legacy
  Lower
  Escape(NameCase)
}

///|
fn NameCase::converts(self : NameCase, entry : @zip.DirectoryEntry) -> Bool {
  let os = entry.creator_system()
  if os is (0 | 5 | 6 | 11) && (entry.external_attributes() & 0x08) != 0 {
    return false
  }
  match self {
    Original => false
    Legacy => os is (0 | 2 | 4 | 9 | 10 | 15 | 17)
    Lower => true
    Escape(base) => base.converts(entry)
  }
}

///|
pub fn NameCase::name(self : NameCase, entry : @zip.DirectoryEntry) -> String {
  if self is Escape(base) {
    let out = StringBuilder()
    for c in base.name(entry) {
      if c.to_int() < 128 {
        out.write_char(c)
      } else {
        let wide = c.to_int() > 65535
        out.write_string(if wide { "#L" } else { "#U" })
        out.write_string(
          c
          .to_int()
          .to_string(radix=16)
          .pad_start(if wide { 6 } else { 4 }, '0'),
        )
      }
    }
    return out.to_string()
  }
  if self.converts(entry) {
    entry.name().to_lower()
  } else {
    entry.name()
  }
}

///|
fn deflate_level(flags : UInt32) -> String {
  ["N", "X", "F", "S"][((flags >> 1) & 3).reinterpret_as_int()]
}

///|
fn method_name(id : Int32, flags : UInt32) -> String {
  match id {
    0 => "Stored"
    1 => "Shrunk"
    2..<=5 => "Reduce" + (id - 1).to_string()
    6 => "Implode"
    7 => "Token"
    8 | 9 => (if id == 8 { "Defl:" } else { "Def64" }) + deflate_level(flags)
    10 => "ImplDCL"
    12 => "BZip2"
    14 => "LZMA"
    18 => "Terse"
    19 => "IBMLZ77"
    97 => "WavPack"
    98 => "PPMd"
    _ => "Unk:" + id.to_string().pad_start(3, '0')
  }
}

///|
fn ratio_tenths(size : UInt64, packed : UInt64) -> Int64 {
  if size == 0UL {
    return 0L
  }
  let difference = if size >= packed { size - packed } else { packed - size }
  let tenths = if size > 2000000UL {
    let unit = size / 1000UL
    (difference + unit / 2UL) / unit
  } else {
    (difference * 1000UL + size / 2UL) / size
  }
  if size < packed {
    -tenths.reinterpret_as_int64()
  } else {
    tenths.reinterpret_as_int64()
  }
}

///|
fn ratio(size : UInt64, packed : UInt64) -> String {
  let percent = (ratio_tenths(size, packed).abs() + 5L) / 10L
  let sign = if size < packed && percent != 100L { "-" } else { "" }
  (sign + percent.to_string() + "%").pad_start(4, ' ')
}

///|
fn payload_size(entry : @zip.DirectoryEntry) -> UInt64 {
  let size = entry.compressed_size()
  if entry.is_encrypted() && size >= 12UL {
    size - 12UL
  } else {
    size
  }
}

///|
priv enum TimeStyle {
  Table
  Calendar
  Decimal
}

///|
priv struct Clock {
  mut zone : @time_zone.Zone?
}

///|
async fn Clock::timestamp(
  self : Clock,
  entry : @zip.DirectoryEntry,
  detail : Detail,
  style : TimeStyle,
) -> String {
  if detail.modified is Some(seconds) {
    let zone = match self.zone {
      Some(value) => value
      None => {
        let value = @time_zone.load(fallback_utc=true)
        self.zone = Some(value)
        value
      }
    }
    return @time_zone.format(
      zone.at_unix(seconds),
      match style {
        Table => "%Y-%m-%d %H:%M"
        Calendar => "%y-%b-%d %H:%M"
        Decimal => "%Y%m%d.%H%M%S"
      },
    )
  }
  let date = entry.dos_date()
  let time = entry.dos_time()
  fn pair(n : Int32) -> String {
    n.to_string().pad_start(2, '0')
  }
  let year = (date >> 9) + 1980
  let month = (date >> 5) & 15
  let day = pair(date & 31)
  let hour = pair(time >> 11)
  let minute = pair((time >> 5) & 63)
  match style {
    Table => "\{year}-\{pair(month)}-\{day} \{hour}:\{minute}"
    Decimal =>
      "\{year}\{pair(month)}\{day}.\{hour}\{minute}\{pair((time & 31) * 2)}"
    Calendar => {
      let label = [
          "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov",
          "Dec",
        ]
        .get(month - 1)
        .unwrap_or(month.to_string().pad_start(3, '0'))
      "\{pair(year % 100)}-\{label}-\{day} \{hour}:\{minute}"
    }
  }
}

///|
pub async fn table(
  directory : @zip.Directory,
  selected : ArrayView[Int32],
  size : Int32,
  read : async (Int32, Int32) -> BytesView,
  names~ : NameCase,
  verbose~ : Bool,
  quiet~ : Int32,
) -> Unit {
  let details = directory_details(size, directory, read)
  if quiet < 2 {
    let (heading, rule) = if verbose {
      (
        " Length   Method    Size  Cmpr    Date    Time   CRC-32   Name", "--------  ------  ------- ---- ---------- ----- --------  ----",
      )
    } else {
      (
        "  Length      Date    Time    Name", "---------  ---------- -----   ----",
      )
    }
    @stdio.stdout.text.write(
      if names is Original {
        heading + "\n" + rule + "\n"
      } else {
        heading + " (\"^\" ==> case\n" + rule + "   conversion)\n"
      },
    )
  }
  let clock : Clock = { zone: None, }
  let mut total = 0UL
  let mut compressed = 0UL
  for i in selected {
    let entry = directory.entries()[i]
    let detail = details[i]
    let stamp = clock.timestamp(entry, detail, Table)
    let length = entry.uncompressed_size()
    let packed = payload_size(entry)
    let row = if verbose {
      length.to_string().pad_start(8, ' ') +
      "  " +
      method_name(entry.method_id(), detail.flags).pad_end(7, ' ') +
      packed.to_string().pad_start(8, ' ') +
      " " +
      ratio(length, packed) +
      " " +
      stamp +
      " " +
      entry.crc32().to_string(radix=16).pad_start(8, '0') +
      " "
    } else {
      length.to_string().pad_start(9, ' ') + "  " + stamp + "  "
    }
    let mark = if names.converts(entry) { "^" } else { " " }
    @stdio.stdout.text.write(
      row + mark + display_name(names.name(entry)) + "\n",
    )
    if quiet == 0 {
      print_comment(detail.comment)
    }
    total += length
    compressed += packed
  }
  if quiet < 2 {
    let count = selected.length().to_string() +
      (if selected.length() == 1 { " file\n" } else { " files\n" })
    @stdio.stdout.text.write(
      if verbose {
        "--------          -------  ---                            -------\n" +
        total.to_string().pad_start(8, ' ') +
        "         " +
        compressed.to_string().pad_start(8, ' ') +
        " " +
        ratio(total, compressed) +
        "                            " +
        count
      } else {
        "---------                     -------\n" +
        total.to_string().pad_start(9, ' ') +
        "                     " +
        count
      },
    )
  }
}
