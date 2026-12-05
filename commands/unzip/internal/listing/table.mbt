///|
fn method_name(id : Int32, flags : UInt32) -> String {
  match id {
    0 => "Stored"
    1 => "Shrunk"
    2..<=5 => "Reduce" + (id - 1).to_string()
    6 => "Implode"
    7 => "Token"
    8 | 9 => {
      let level = ["N", "X", "F", "S"][((flags >> 1) & 3).reinterpret_as_int()]
      (if id == 8 { "Defl:" } else { "Def64" }) + level
    }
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
fn ratio(size : UInt64, packed : UInt64) -> String {
  if size == 0UL {
    return "  0%"
  }
  let difference = if size >= packed { size - packed } else { packed - size }
  let tenths = if size > 2000000UL {
    let unit = size / 1000UL
    (difference + unit / 2UL) / unit
  } else {
    (difference * 1000UL + size / 2UL) / size
  }
  let percent = (tenths + 5UL) / 10UL
  let sign = if size < packed && percent != 100UL { "-" } else { "" }
  (sign + percent.to_string() + "%").pad_start(4, ' ')
}

///|
fn dos_timestamp(entry : @zip.DirectoryEntry) -> String {
  let date = entry.dos_date()
  let time = entry.dos_time()
  fn pair(n : Int32) -> String {
    n.to_string().pad_start(2, '0')
  }
  ((date >> 9) + 1980).to_string() +
  "-" +
  pair((date >> 5) & 15) +
  "-" +
  pair(date & 31) +
  " " +
  pair(time >> 11) +
  ":" +
  pair((time >> 5) & 63)
}

///|
pub async fn table(
  directory : @zip.Directory,
  selected : ArrayView[Int32],
  size : Int32,
  read : async (Int32, Int32) -> BytesView,
  verbose~ : Bool,
  quiet~ : Int32,
) -> Unit {
  let details = directory_details(size, directory, read)
  if quiet < 2 {
    @stdio.stdout.text.write(
      if verbose {
        " Length   Method    Size  Cmpr    Date    Time   CRC-32   Name\n--------  ------  ------- ---- ---------- ----- --------  ----\n"
      } else {
        "  Length      Date    Time    Name\n---------  ---------- -----   ----\n"
      },
    )
  }
  let mut zone : @time_zone.Zone? = None
  let mut total = 0UL
  let mut compressed = 0UL
  for i in selected {
    let entry = directory.entries()[i]
    let detail = details[i]
    let stamp = match detail.modified {
      Some(seconds) => {
        let timezone = match zone {
          Some(value) => value
          None => {
            let value = @time_zone.load(fallback_utc=true)
            zone = Some(value)
            value
          }
        }
        @time_zone.format(timezone.at_unix(seconds), "%Y-%m-%d %H:%M")
      }
      None => dos_timestamp(entry)
    }
    let length = entry.uncompressed_size()
    let packed = entry.compressed_size() -
      (if entry.is_encrypted() && entry.compressed_size() >= 12UL {
        12UL
      } else {
        0UL
      })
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
      "  "
    } else {
      length.to_string().pad_start(9, ' ') + "  " + stamp + "   "
    }
    @stdio.stdout.text.write(row + entry.name() + "\n")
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
