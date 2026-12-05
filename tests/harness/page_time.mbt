///|
fn decimal_field(text : StringView, start : Int32, count : Int32) -> Int32? {
  let mut n = 0
  for i in start..<(start + count) {
    let c = text[i]
    if !(c is ('0'..<='9')) {
      return None
    }
    n = n * 10 + c.to_int() - 48
  }
  Some(n)
}

///|
fn page_time_length(line : StringView) -> Int32? {
  let (length, year, month, day, clock) = if line.length() > 16 &&
    line[4] == '-' &&
    line[7] == '-' &&
    line[10] == ' ' &&
    line[13] == ':' {
    (
      16,
      decimal_field(line, 0, 4),
      decimal_field(line, 5, 2),
      decimal_field(line, 8, 2),
      11,
    )
  } else if line.length() > 17 &&
    line[3] == ' ' &&
    line[6] == ' ' &&
    line[9] == ':' &&
    line[12] == ' ' {
    let months = [
      "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov",
      "Dec",
    ]
    let month = months.search_by(s => s[:] == line[:3]).map(i => i + 1)
    let day = if line[4] == ' ' {
      decimal_field(line, 5, 1)
    } else {
      decimal_field(line, 4, 2)
    }
    (17, decimal_field(line, 13, 4), month, day, 7)
  } else {
    return None
  }
  guard year is Some(y) &&
    y > 0 &&
    month is Some(m) &&
    m >= 1 &&
    m <= 12 &&
    day is Some(d) &&
    d >= 1 &&
    decimal_field(line, clock, 2) is Some(h) &&
    h < 24 &&
    decimal_field(line, clock + 3, 2) is Some(minute) &&
    minute < 60 else {
    return None
  }
  let last = match m {
    2 => if y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) { 29 } else { 28 }
    4 | 6 | 9 | 11 => 30
    _ => 31
  }
  guard d <= last && line[length:].trim_start(chars=" ").has_prefix("diff ") else {
    return None
  }
  Some(length)
}

///|
fn ends_page_title(line : String) -> Bool {
  guard line.rev_find(" Page ") is Some(p) else { return false }
  let number = line[p + 6:]
  !number.is_empty() &&
  !number.has_prefix("0") &&
  number.iter().all(c => c is ('0'..<='9'))
}

///|
/// A quoted option may put newlines inside the title. The body and footer
/// still occupy 61 lines after the header, independently of the title height.
fn normalize_page_times(text : String) -> String {
  let lines = text.split("\n").map(StringView::to_owned).collect()
  let mut i = 2
  while i + 2 < lines.length() && lines[i - 2] == "" && lines[i - 1] == "" {
    guard page_time_length(lines[i][:]) is Some(length) else { break }
    let mut end = i
    while end + 2 < lines.length() &&
          !(ends_page_title(lines[end]) &&
          lines[end + 1] == "" &&
          lines[end + 2] == "") {
      end += 1
    }
    guard end + 2 < lines.length() else { break }
    lines[i] = (if length == 16 { "<ISO minute>" } else { "<POSIX minute>" }) +
      lines[i][length:].to_owned()
    i = end + 66
  }
  lines.join("\n")
}
