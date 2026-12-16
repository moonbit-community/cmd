///|
pub(all) suberror FormatError {
  FormatError(String)
}

///|
const MAX_FRACTION_WIDTH = 1000000

///|
fn space_pad(value : Int32) -> String {
  if value < 10 {
    " " + value.to_string()
  } else {
    value.to_string()
  }
}

///|
fn weekday_number(day : @time.Weekday) -> Int32 {
  match day {
    Monday => 1
    Tuesday => 2
    Wednesday => 3
    Thursday => 4
    Friday => 5
    Saturday => 6
    Sunday => 7
  }
}

///|
fn pad(value : Int32, width : Int32) -> String {
  let text = value.to_string()
  if text.length() >= width {
    text
  } else if value < 0 {
    "-" + "0".repeat(width - text.length()) + text[1:].to_owned()
  } else {
    "0".repeat(width - text.length()) + text
  }
}

///|
fn weekday_short(value : @time.Weekday) -> String {
  match value {
    Monday => "Mon"
    Tuesday => "Tue"
    Wednesday => "Wed"
    Thursday => "Thu"
    Friday => "Fri"
    Saturday => "Sat"
    Sunday => "Sun"
  }
}

///|
fn weekday_long(value : @time.Weekday) -> String {
  match value {
    Monday => "Monday"
    Tuesday => "Tuesday"
    Wednesday => "Wednesday"
    Thursday => "Thursday"
    Friday => "Friday"
    Saturday => "Saturday"
    Sunday => "Sunday"
  }
}

///|
fn month_short(month : Int32) -> String {
  [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov",
    "Dec",
  ][month - 1]
}

///|
fn month_long(month : Int32) -> String {
  [
    "January", "February", "March", "April", "May", "June", "July", "August", "September",
    "October", "November", "December",
  ][month - 1]
}

///|
fn compact_offset(offset : @time.ZoneOffset) -> String {
  let seconds = offset.seconds()
  let sign = if seconds < 0 { "-" } else { "+" }
  let absolute = if seconds < 0 { -seconds } else { seconds }
  sign + pad(absolute / 3600, 2) + pad(absolute / 60 % 60, 2)
}

///|
pub fn format(
  value : @time.ZonedDateTime,
  format : String,
  abbreviation? : String,
) -> String raise FormatError {
  let chars : Array[Char] = format.iter().collect()
  let output = StringBuilder()
  let mut index = 0
  while index < chars.length() {
    if chars[index] != '%' || index + 1 >= chars.length() {
      output.write_char(chars[index])
      index += 1
      continue
    }
    let code = chars[index + 1]
    let rendered = match code {
      '%' => "%"
      'Y' => pad(value.year(), 4)
      'y' => pad((value.year() % 100).abs(), 2)
      'm' => pad(value.month(), 2)
      'd' => pad(value.day(), 2)
      'e' =>
        if value.day() < 10 {
          " \{value.day()}"
        } else {
          value.day().to_string()
        }
      'H' => pad(value.hour(), 2)
      'M' => pad(value.minute(), 2)
      'S' => pad(value.second(), 2)
      'j' => pad(value.ordinal(), 3)
      'a' => weekday_short(value.weekday())
      'A' => weekday_long(value.weekday())
      'b' | 'h' => month_short(value.month())
      'B' => month_long(value.month())
      'F' =>
        "\{pad(value.year(), 4)}-\{pad(value.month(), 2)}-\{pad(value.day(), 2)}"
      'T' =>
        "\{pad(value.hour(), 2)}:\{pad(value.minute(), 2)}:\{pad(value.second(), 2)}"
      'R' => "\{pad(value.hour(), 2)}:\{pad(value.minute(), 2)}"
      's' => value.to_unix_second().to_string()
      'N' => pad(value.nanosecond(), 9)
      '0'..<='9' => {
        let mut end = index + 1
        let mut width = 0
        while end < chars.length() && chars[end] is ('0'..<='9') {
          width = width * 10 + chars[end].to_int() - 48
          guard width <= MAX_FRACTION_WIDTH else {
            raise FormatError("fractional width out of range")
          }
          end += 1
        }
        guard chars.get(end) == Some('N') else {
          raise FormatError(
            "unsupported format directive or modifier: %" + code.to_string(),
          )
        }
        index = end - 1
        let nanos = pad(value.nanosecond(), 9)
        if width == 0 {
          nanos
        } else if width <= 9 {
          nanos[:width].to_owned()
        } else {
          nanos + "0".repeat(width - 9)
        }
      }
      'z' => compact_offset(value.offset())
      'Z' => abbreviation.unwrap_or(value.offset().abbreviation())
      'C' => pad((value.year() - (value.year() % 100 + 100) % 100) / 100, 2)
      'D' | 'x' =>
        pad(value.month(), 2) +
        "/" +
        pad(value.day(), 2) +
        "/" +
        pad((value.year() % 100 + 100) % 100, 2)
      'X' =>
        pad(value.hour(), 2) +
        ":" +
        pad(value.minute(), 2) +
        ":" +
        pad(value.second(), 2)
      'c' =>
        weekday_short(value.weekday()) +
        " " +
        month_short(value.month()) +
        " " +
        space_pad(value.day()) +
        " " +
        pad(value.hour(), 2) +
        ":" +
        pad(value.minute(), 2) +
        ":" +
        pad(value.second(), 2) +
        " " +
        pad(value.year(), 4)
      'I' => pad((value.hour() + 11) % 12 + 1, 2)
      'k' => space_pad(value.hour())
      'l' => space_pad((value.hour() + 11) % 12 + 1)
      'p' => if value.hour() < 12 { "AM" } else { "PM" }
      'P' => if value.hour() < 12 { "am" } else { "pm" }
      'r' =>
        pad((value.hour() + 11) % 12 + 1, 2) +
        ":" +
        pad(value.minute(), 2) +
        ":" +
        pad(value.second(), 2) +
        (if value.hour() < 12 { " AM" } else { " PM" })
      'n' => "\n"
      't' => "\t"
      'u' => weekday_number(value.weekday()).to_string()
      'w' => (weekday_number(value.weekday()) % 7).to_string()
      'U' =>
        pad((value.ordinal() + 6 - weekday_number(value.weekday()) % 7) / 7, 2)
      'W' => pad((value.ordinal() + 7 - weekday_number(value.weekday())) / 7, 2)
      'V' | 'g' | 'G' => {
        let thursday = value
          .to_plain_date()
          .add_days((4 - weekday_number(value.weekday())).to_int64()) catch {
            _ =>
              raise FormatError(
                "ISO week-year outside the supported date range",
              )
          }
        match code {
          'V' => pad((thursday.ordinal() - 1) / 7 + 1, 2)
          'g' => pad((thursday.year() % 100 + 100) % 100, 2)
          _ => pad(thursday.year(), 4)
        }
      }
      'q' => ((value.month() - 1) / 3 + 1).to_string()
      ':' => {
        let mut colons = 1
        while chars.get(index + 1 + colons) == Some(':') {
          colons += 1
        }
        if colons > 3 || chars.get(index + 1 + colons) != Some('z') {
          raise FormatError("unsupported offset directive")
        }
        index += colons
        let raw = compact_offset(value.offset())
        let seconds = value.offset().seconds().abs() % 60
        let hours = raw[:3].to_owned()
        let minutes = raw[3:].to_owned()
        if colons == 2 || (colons == 3 && seconds != 0) {
          hours + ":" + minutes + ":" + pad(seconds, 2)
        } else if colons == 3 && minutes == "00" {
          hours
        } else {
          hours + ":" + minutes
        }
      }
      '-' | '_' | '^' | '#' | '+' | 'E' | 'O' =>
        raise FormatError(
          "unsupported format directive or modifier: %" + code.to_string(),
        )
      _ => "%" + code.to_string()
    }
    output.write_string(rendered)
    index += 2
  }
  output.to_string()
}
