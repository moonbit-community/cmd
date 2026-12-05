///|
async fn render_file(
  path : String,
  zone : @time_zone.Zone,
  format : String,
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
      let text = @time_zone.format(
        instant,
        format,
        abbreviation=zone.abbreviation(instant.to_unix_second()),
      )
      @stdio.stdout.text.write(text + "\n")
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
