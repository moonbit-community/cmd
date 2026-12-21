///|
pub(all) suberror FormatError {
  FormatError(String)
}

///|
const MAX_FRACTION_WIDTH = 1000000

///|
let weekdays : ReadOnlyArray[String] = [
  "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday",
]

///|
let months : ReadOnlyArray[String] = [
  "January", "February", "March", "April", "May", "June", "July", "August", "September",
  "October", "November", "December",
]

///|
fn pad(value : Int32, width~ : Int32 = 2) -> String {
  let text = value.to_string()
  if text.length() >= width {
    return text
  }
  let padding = "0".repeat(width - text.length())
  if value < 0 {
    "-" + padding + text[1:].to_owned()
  } else {
    padding + text
  }
}

///|
fn write_two(out : StringBuilder, n : Int32, space~ : Bool = false) -> Unit {
  out.write_char(
    if space && n < 10 {
      ' '
    } else {
      (48 + n / 10).unsafe_to_char()
    },
  )
  out.write_char((48 + n % 10).unsafe_to_char())
}

///|
fn write_clock(
  out : StringBuilder,
  hour : Int32,
  value : @time.ZonedDateTime,
  seconds~ : Bool = true,
) -> Unit {
  write_two(out, hour)
  out.write_char(':')
  write_two(out, value.minute())
  if seconds {
    out.write_char(':')
    write_two(out, value.second())
  }
}

///|
fn write_offset(
  out : StringBuilder,
  offset : @time.ZoneOffset,
  colons : Int32,
) -> Unit {
  let seconds = offset.seconds()
  let magnitude = seconds.abs()
  out.write_char(if seconds < 0 { '-' } else { '+' })
  write_two(out, magnitude / 3600)
  if colons == 3 && magnitude % 3600 == 0 {
    return
  }
  if colons > 0 {
    out.write_char(':')
  }
  write_two(out, magnitude / 60 % 60)
  if colons == 2 || (colons == 3 && magnitude % 60 != 0) {
    out.write_char(':')
    write_two(out, magnitude % 60)
  }
}

///|
fn unsupported(code : UInt16) -> FormatError {
  FormatError(
    "unsupported format directive or modifier: %" +
    code.to_int().unsafe_to_char().to_string(),
  )
}

///|
pub fn format(
  value : @time.ZonedDateTime,
  format : String,
  abbreviation? : String,
) -> String raise FormatError {
  let out = StringBuilder()
  let date = value.to_plain_date()
  let mut pos = 0
  while pos < format.length() {
    let start = pos
    while pos < format.length() && format[pos] != '%' {
      pos += 1
    }
    if pos + 1 >= format.length() {
      if start == 0 {
        return format
      }
      out.write_view(format[start:])
      break
    }
    if start < pos {
      out.write_view(format[start:pos])
    }
    pos += 1
    let code = format[pos]
    match code {
      '%' => out.write_char('%')
      'Y' => out.write_string(pad(date.year(), width=4))
      'y' => write_two(out, (date.year() % 100).abs())
      'C' =>
        out.write_string(
          if date.year() < 0 && date.year() > -100 {
            "-0"
          } else {
            pad(date.year() / 100)
          },
        )
      'm' => write_two(out, date.month())
      'd' | 'e' => write_two(out, date.day(), space=code == 'e')
      'H' | 'k' => write_two(out, value.hour(), space=code == 'k')
      'M' => write_two(out, value.minute())
      'S' => write_two(out, value.second())
      'j' => out.write_string(pad(value.ordinal(), width=3))
      'a' => out.write_view(weekdays[weekday(date)][:3])
      'A' => out.write_string(weekdays[weekday(date)])
      'b' | 'h' => out.write_view(months[date.month() - 1][:3])
      'B' => out.write_string(months[date.month() - 1])
      'F' => {
        out.write_string(pad(date.year(), width=4))
        out.write_char('-')
        write_two(out, date.month())
        out.write_char('-')
        write_two(out, date.day())
      }
      'T' | 'X' | 'R' =>
        write_clock(out, value.hour(), value, seconds=code != 'R')
      's' => out.write_string(value.to_unix_second().to_string())
      'N' | '0'..<='9' => {
        let mut width = 0
        while pos < format.length() && format[pos] is ('0'..<='9' as digit) {
          width = width * 10 + digit.to_int() - 48
          guard width <= MAX_FRACTION_WIDTH else {
            raise FormatError("fractional width out of range")
          }
          pos += 1
        }
        guard pos < format.length() && format[pos] == 'N' else {
          raise unsupported(code)
        }
        let nanos = pad(value.nanosecond(), width=9)
        if width > 0 && width < 9 {
          out.write_view(nanos[:width])
        } else {
          out.write_string(nanos)
          if width > 9 {
            out.write_string("0".repeat(width - 9))
          }
        }
      }
      'z' | ':' => {
        let start = pos
        while pos < format.length() && format[pos] == ':' {
          pos += 1
        }
        let colons = pos - start
        guard colons <= 3 && pos < format.length() && format[pos] == 'z' else {
          raise FormatError("unsupported offset directive")
        }
        write_offset(out, value.offset(), colons)
      }
      'Z' =>
        out.write_string(abbreviation.unwrap_or(value.offset().abbreviation()))
      'D' | 'x' => {
        write_two(out, date.month())
        out.write_char('/')
        write_two(out, date.day())
        out.write_char('/')
        write_two(out, (date.year() % 100).abs())
      }
      'c' => {
        out.write_view(weekdays[weekday(date)][:3])
        out.write_char(' ')
        out.write_view(months[date.month() - 1][:3])
        out.write_char(' ')
        write_two(out, date.day(), space=true)
        out.write_char(' ')
        write_clock(out, value.hour(), value)
        out.write_char(' ')
        out.write_string(pad(date.year(), width=4))
      }
      'I' | 'l' =>
        write_two(out, (value.hour() + 11) % 12 + 1, space=code == 'l')
      'p' => out.write_string(if value.hour() < 12 { "AM" } else { "PM" })
      'P' => out.write_string(if value.hour() < 12 { "am" } else { "pm" })
      'r' => {
        write_clock(out, (value.hour() + 11) % 12 + 1, value)
        out.write_string(if value.hour() < 12 { " AM" } else { " PM" })
      }
      'n' => out.write_char('\n')
      't' => out.write_char('\t')
      'u' => out.write_string(((weekday(date) + 6) % 7 + 1).to_string())
      'w' => out.write_string(weekday(date).to_string())
      'U' | 'W' => {
        let day = weekday(date)
        let index = if code == 'U' { day } else { (day + 6) % 7 }
        write_two(out, (date.ordinal() + 6 - index) / 7)
      }
      'V' | 'g' | 'G' => {
        let day = (weekday(date) + 6) % 7
        let thursday = date.add_days((3 - day).to_int64()) catch {
          _ =>
            raise FormatError("ISO week-year outside the supported date range")
        }
        match code {
          'V' => write_two(out, (thursday.ordinal() - 1) / 7 + 1)
          'g' => {
            // GNU applies the ISO year adjustment to the signed remainder.
            // At the end of year -200, ISO year -199 therefore prints 01.
            let year = thursday.year()
            let short = if year < 0 {
              let adjustment = year - date.year()
              (date.year() % 100 + adjustment).abs() % 100
            } else {
              year % 100
            }
            write_two(out, short)
          }
          _ => out.write_string(pad(thursday.year(), width=4))
        }
      }
      'q' => out.write_string(((date.month() - 1) / 3 + 1).to_string())
      '-' | '_' | '^' | '#' | '+' | 'E' | 'O' => raise unsupported(code)
      _ => {
        // Leave the entire unknown character in the next literal span.
        out.write_char('%')
        continue
      }
    }
    pos += 1
  }
  out.to_string()
}
