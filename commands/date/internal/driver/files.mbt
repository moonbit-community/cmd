///|
async fn debug_instant(instant : @time.ZonedDateTime, format : String) -> Unit {
  let stamp = @time_zone.format(instant, "%s.%N")
  let display = @time_zone.format(instant, "%F %T (UTC%:z)")
  @stdio.stderr.text.write(
    "date: final: \{stamp} (epoch-seconds)\ndate: final: (Y-M-D) \{display}\ndate: output format: '\{format}'\n",
  )
}

///|
async fn print_instant(
  instant : @time.ZonedDateTime,
  zone : @time_zone.Zone,
  format : String,
  debug : Bool,
) -> Unit {
  if debug {
    debug_instant(instant, format)
  }
  let text = @time_zone.format(
    instant,
    format,
    abbreviation=zone.abbreviation(instant.to_unix_second()),
  )
  @stdio.stdout.text.write(text + "\n")
}

///|
async fn render_file(
  path : String,
  zone : @time_zone.Zone,
  format : String,
  debug : Bool,
) -> Int32 {
  async fn records(reader : &@io.BinaryReader) -> Int32 {
    let scanner = @stream.LineScanner::from_binary(reader)
    let mut status = 0
    while scanner.next() is Some(record) {
      let instant = parse_instant(
        @utf8.decode(record.data, ignore_bom=false),
        zone,
      ) catch {
        _ => {
          @stdio.stderr.text.write(
            "date: invalid date " + @quoting.locale_quote(record.data) + "\n",
          )
          status = 1
          continue
        }
      }
      print_instant(instant, zone, format, debug)
    }
    status
  }
  if path == "-" {
    return records(@stdio.stdin)
  }
  let file = @fs.open(path, mode=ReadOnly) catch {
    @os_error.OsError(kind, ..) as err => {
      let message = match kind {
        NotFound => "No such file or directory"
        NotDirectory => "Not a directory"
        AccessDenied => "Permission denied"
        _ => err.to_string()
      }
      raise DateError(path + ": " + message)
    }
    err => raise err
  }
  defer file.close()
  records(file)
}
