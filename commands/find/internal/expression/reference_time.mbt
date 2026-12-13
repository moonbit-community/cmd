///|
const DATE_SPACE = " \t\r\n\u000b\u000c"

///|
// GNU truncates fractional seconds toward negative infinity at nanosecond precision.
fn fraction_ns(digits : StringView, negative~ : Bool = false) -> Int32 {
  let mut value = 0
  for i in 0..<9 {
    value = value * 10
    if i < digits.length() {
      value += digits[i].to_int() - 48
    }
  }
  if negative && digits.length() > 9 && digits[9:].iter().any(c => c != '0') {
    value + 1
  } else {
    value
  }
}

///|
fn epoch_reference(raw : StringView) -> @fsops.FileTimestamp raise {
  let raw = raw.trim(chars=DATE_SPACE)
  let negative = raw.has_prefix("-")
  let number = if negative || raw.has_prefix("+") {
    raw[1:].trim_start(chars=DATE_SPACE)
  } else {
    raw
  }
  let (whole, nanos) = lexmatch number with longest {
    (re"^[0-9]+" as whole) + re"[.,]" + (re"[0-9]+$" as fraction) =>
      (whole, fraction_ns(fraction, negative~))
    re"^[0-9]+$" as whole => (whole, 0)
    _ => fail("invalid epoch seconds")
  }
  let digits = whole.trim_start(chars="0")
  let seconds = if digits.is_empty() {
    0L
  } else if negative {
    @string.parse_int64("-" + digits.to_owned(), radix=10)
  } else {
    @string.parse_int64(digits, radix=10)
  }
  if !negative || nanos == 0 {
    return { seconds, nanoseconds: nanos, }
  }
  guard seconds > -9223372036854775808L else { fail("epoch out of range") }
  { seconds: seconds - 1L, nanoseconds: 1000000000 - nanos, }
}

///|
fn named_offset(text : StringView) -> Int32? {
  guard text.length() <= 4 else { return None }
  let name = text.to_owned().to_upper()
  // Fixed offsets from the findutils 4.10.0 parse-datetime zone table.
  let hour = match name {
    "Z" | "UTC" | "UT" | "GMT" | "WET" => 0
    "SST" => -12
    "HST" | "HAST" => -10
    "AKST" | "HADT" => -9
    "PST" | "AKDT" => -8
    "MST" | "PDT" => -7
    "CST" | "MDT" => -6
    "EST" | "CDT" => -5
    "AST" | "CLT" | "EDT" => -4
    "ART" | "BRT" | "ADT" | "CLST" => -3
    "BRST" => -2
    "NST" => return Some(-12600)
    "NDT" => return Some(-9000)
    "WEST" | "BST" | "WAT" | "CET" | "MET" | "MEZ" => 1
    "CEST" | "MEST" | "MESZ" | "EET" | "CAT" | "SAST" => 2
    "EEST" | "EAT" | "MSK" => 3
    "MSD" => 4
    "IST" => return Some(19800)
    "SGT" => 8
    "KST" | "JST" => 9
    "GST" => 10
    "NZST" => 12
    "NZDT" => 13
    _ if name.length() == 1 =>
      match name[0] {
        'A'..<='I' => name[0].to_int() - 64
        'K'..<='M' => name[0].to_int() - 65
        'N'..<='Y' => 77 - name[0].to_int()
        _ => return None
      }
    _ => return None
  }
  Some(hour * 3600)
}

///|
fn zone_seconds(text : StringView, has_time~ : Bool) -> Int32? raise {
  let text = text.trim(chars=DATE_SPACE)
  if text.is_empty() {
    return None
  }
  if text is ("J" | "j") {
    return None
  }
  guard has_time || !(text is ("T" | "t")) else { fail("missing clock time") }
  if named_offset(text) is Some(offset) {
    return Some(offset)
  }
  guard has_time && (text.has_prefix("+") || text.has_prefix("-")) else {
    fail("invalid timezone")
  }
  let (hour, minute) = lexmatch text[1:] with longest {
    (re"^[0-9]{1,2}" as h) + re":" + (re"[0-9]{1,2}$" as m) =>
      (@string.parse_int(h, radix=10), @string.parse_int(m, radix=10))
    re"^[0-9]{3,4}$" as compact => {
      let digits = @string.parse_int(compact, radix=10)
      (digits / 100, digits % 100)
    }
    re"^[0-9]{1,2}$" as h => (@string.parse_int(h, radix=10), 0)
    _ => fail("invalid timezone offset")
  }
  let seconds = 60 * (hour * 60 + minute)
  guard seconds <= 86400 else { fail("timezone offset out of range") }
  Some(if text.has_prefix("-") { -seconds } else { seconds })
}

///|
fn month_number(text : StringView) -> Int32 raise {
  if text[0] is ('0'..<='9') {
    return @string.parse_int(text, radix=10)
  }
  let name = text.to_owned().to_lower()
  match name {
    "jan" | "january" => 1
    "feb" | "february" => 2
    "mar" | "march" => 3
    "apr" | "april" => 4
    "may" => 5
    "jun" | "june" => 6
    "jul" | "july" => 7
    "aug" | "august" => 8
    "sep" | "sept" | "september" => 9
    "oct" | "october" => 10
    "nov" | "november" => 11
    "dec" | "december" => 12
    _ => fail("invalid month")
  }
}

///|
fn calendar_date(text : StringView) -> (@time.PlainDate, StringView)? raise {
  let (year, month, day, tail) = lexmatch text with longest {
    (re"^[0-9]{4}" as y) +
    (re"[\-/]" as first) +
    (re"[0-9]{1,2}" as m) +
    (re"[\-/]" as second) +
    (re"[0-9]{1,2}" as d) +
    (re"(.|\n)*$" as tail) => {
      guard first == second else { fail("inconsistent date separators") }
      (y, m, d, tail)
    }
    (re"^[0-9]{1,2}" as m) +
    re"/" +
    (re"[0-9]{1,2}" as d) +
    re"/" +
    (re"[0-9]{2}([0-9]{2})?" as y) +
    (re"(.|\n)*$" as tail) => (y, m, d, tail)
    (re"^[a-zA-Z]+" as m) +
    re"([[:space:]]+|-)" +
    (re"[0-9]{1,2}" as d) +
    re"(,?[[:space:]]+|-)" +
    (re"[0-9]{2}([0-9]{2})?" as y) +
    (re"(.|\n)*$" as tail) => (y, m, d, tail)
    (re"^[0-9]{1,2}" as d) +
    re"([[:space:]]+|-)" +
    (re"[a-zA-Z]+" as m) +
    re"([[:space:]]+|-)" +
    (re"[0-9]{2}([0-9]{2})?" as y) +
    (re"(.|\n)*$" as tail) => (y, m, d, tail)
    (re"^[0-9]{4}" as y) + (re"[0-9]{2}" as m) + (re"[0-9]{2}$" as d) =>
      (y, m, d, ""[:])
    _ => return None
  }
  if !tail.is_empty() && tail[0] is ('0'..<='9' | ':' | ',' | '.') {
    fail("missing date and time separator")
  }
  let y = @string.parse_int(year, radix=10)
  let y = if year.length() == 2 {
    y + (if y < 69 { 2000 } else { 1900 })
  } else {
    y
  }
  let date = @time.PlainDate::of(
    y,
    month_number(month),
    @string.parse_int(day, radix=10),
  )
  Some((date, tail.trim_start(chars=DATE_SPACE)))
}

///|
async fn calendar_reference(
  text : StringView,
  now : Int64,
) -> (@time.PlainDateTime, Int32?) {
  let (date, tail) = match calendar_date(text) {
    Some(pair) => pair
    None => {
      let (days, clock) = lexmatch text with longest {
        (re"^yesterday[[:space:]]+", after=time) => (-1L, time)
        (re"^tomorrow[[:space:]]+", after=time) => (1L, time)
        (re"^(today|now)[[:space:]]+", after=time) => (0L, time)
        _ => (0L, text)
      }
      guard !clock.is_empty() && clock[0] is ('0'..<='9') else {
        fail("invalid calendar date")
      }
      let today = @time_zone.load(fallback_utc=true)
        .at_unix(now)
        .to_plain_date()
      (today.add_days(days), clock)
    }
  }
  let after_t = tail.has_prefix("T") || tail.has_prefix("t")
  let tail = if after_t { tail[1:].trim_start(chars=DATE_SPACE) } else { tail }
  let mut end = 0
  while end < tail.length() && tail[end] is ('0'..<='9' | ':' | '.' | ',') {
    end += 1
  }
  guard !after_t || end > 0 else { fail("missing clock time") }
  let suffix = tail[end:].trim_start(chars=DATE_SPACE)
  let (meridian, zone_text) = lexmatch suffix with longest {
    (re"^[AaPp][Mm]" as part) + (re"(.|\n)*$" as rest) => (part, rest)
    _ => (""[:], suffix)
  }
  let zone = zone_seconds(zone_text, has_time=end > 0)
  let (h, m, s, frac) = lexmatch tail[:end] with longest {
    (re"^[0-9]{1,2}" as h) +
    re":" +
    (re"[0-9]{1,2}" as m) +
    re":" +
    (re"[0-9]{1,2}" as s) +
    re"[.,]" +
    (re"[0-9]+$" as f) => (h, m, s, f)
    (re"^[0-9]{1,2}" as h) +
    re":" +
    (re"[0-9]{1,2}" as m) +
    re":" +
    (re"[0-9]{1,2}$" as s) => (h, m, s, ""[:])
    (re"^[0-9]{1,2}" as h) + re":" + (re"[0-9]{1,2}$" as m) =>
      (h, m, "0"[:], ""[:])
    (re"^[0-9]{1,2}" as h) + (re"[0-9]{2}$" as m) => {
      guard !after_t && meridian.is_empty() else {
        fail("invalid compact clock")
      }
      (h, m, "0"[:], ""[:])
    }
    re"^[0-9]{1,2}$" as h => {
      guard !after_t else { fail("missing minutes") }
      (h, "0"[:], "0"[:], ""[:])
    }
    re"^$" => ("0"[:], "0"[:], "0"[:], ""[:])
    _ => fail("invalid clock time")
  }
  let mut hour = @string.parse_int(h, radix=10)
  if !meridian.is_empty() {
    guard hour >= 1 && hour <= 12 else { fail("invalid 12-hour time") }
    hour = hour % 12 + (if meridian[0] is ('p' | 'P') { 12 } else { 0 })
  }
  guard hour < 24 else { fail("invalid hour") }
  let plain = @time.PlainTime::of(
    hour,
    @string.parse_int(m, radix=10),
    @string.parse_int(s, radix=10),
    fraction_ns(frac),
  ).at_date(date)
  (plain, zone)
}

///|
priv enum RelativeTime {
  Midnight
  Shift(months~ : Int64, days~ : Int64, seconds~ : Int64)
}

///|
fn add_relative(total : Int64, count : Int64, factor : Int64) -> Int64 raise {
  guard count >= -9223372036854775808L / factor &&
    count <= 9223372036854775807L / factor else {
    fail("relative time out of range")
  }
  let delta = count * factor
  guard (delta <= 0L || total <= 9223372036854775807L - delta) &&
    (delta >= 0L || total >= -9223372036854775808L - delta) else {
    fail("relative time out of range")
  }
  total + delta
}

///|
fn relative_time(text : StringView) -> RelativeTime? raise {
  if text is ("" | "j") {
    return Some(Midnight)
  }
  let mut rest = text
  let mut months = 0L
  let mut days = 0L
  let mut seconds = 0L
  while !rest.is_empty() {
    let (number, tail) = lexmatch rest with longest {
      (re"^[+\-]?[0-9]+" as n, after=tail) => (n, tail)
      ((re"^(last|this|next|first)" as n) + re"[[:space:]]+", after=tail) =>
        (n, tail)
      _ => (""[:], rest)
    }
    let (unit, tail) = lexmatch tail.trim_start(chars=DATE_SPACE) with longest {
      (re"^[a-z]+" as word, after=tail) => (word, tail)
      _ => return None
    }
    rest = tail.trim_start(chars=DATE_SPACE)
    if number.is_empty() {
      match unit {
        "today" | "now" => continue
        "tomorrow" | "yesterday" => {
          days = add_relative(
            days,
            if unit == "tomorrow" {
              1L
            } else {
              -1L
            },
            1L,
          )
          continue
        }
        _ => ()
      }
    }
    let mut count = match number {
      "" | "next" | "first" => 1L
      "this" => 0L
      "last" => -1L
      digits => @string.parse_int64(digits, radix=10)
    }
    // In GNU's grammar each "ago" or "hence" modifies only its own unit.
    let suffix = lexmatch rest with longest {
      (re"^[a-z]+" as word, after=_) => word
      _ => ""[:]
    }
    if suffix is ("ago" | "hence") {
      if suffix == "ago" {
        guard count != -9223372036854775808L else {
          fail("relative time out of range")
        }
        count = -count
      }
      rest = rest[suffix.length():].trim_start(chars=DATE_SPACE)
    }
    match unit {
      "year" | "years" => months = add_relative(months, count, 12L)
      "month" | "months" => months = add_relative(months, count, 1L)
      "fortnight" | "fortnights" => days = add_relative(days, count, 14L)
      "week" | "weeks" => days = add_relative(days, count, 7L)
      "day" | "days" => days = add_relative(days, count, 1L)
      "hour" | "hours" => seconds = add_relative(seconds, count, 3600L)
      "min" | "mins" | "minute" | "minutes" =>
        seconds = add_relative(seconds, count, 60L)
      "sec" | "secs" | "second" | "seconds" =>
        seconds = add_relative(seconds, count, 1L)
      _ => return None
    }
  }
  Some(Shift(months~, days~, seconds~))
}

///|
// GNU normalizes an overflowing day into the following month. Starting from
// day one prevents a calendar library from clamping January 31 to February 28.
fn shift_date(
  current : @time.PlainDateTime,
  months : Int64,
  days : Int64,
) -> @time.PlainDateTime raise {
  if months == 0L {
    return current.add_days(days)
  }
  guard (months / 12L) is (-2147483648L..<=2147483647L) else {
    fail("year out of range")
  }
  current
  .with_day(1)
  .add_months(months)
  .add_days(add_relative(days, current.day().to_int64() - 1L, 1L))
}

///|
async fn Parser::reference_time(
  self : Parser,
  value : String,
) -> @fsops.FileTimestamp {
  let text = value.trim(chars=DATE_SPACE)
  try {
    if text.has_prefix("@") {
      return epoch_reference(text[1:])
    }
    if named_offset(text) is Some(offset) {
      let today = @time_zone.load(fallback_utc=true)
        .at_unix(self.now.seconds)
        .to_plain_date()
      return {
        seconds: today.to_unix_day() * 86400L - offset.to_int64(),
        nanoseconds: 0,
      }
    }
    let lower = text.to_owned().to_lower()
    let instant = match relative_time(lower[:]) {
      Some(Shift(months~, days~, seconds~)) => {
        let base = if months == 0L && days == 0L {
          self.now.seconds
        } else {
          let zone = @time_zone.load(fallback_utc=true)
          let current = zone.at_unix(self.now.seconds).to_plain_date_time()
          zone.at_local(shift_date(current, months, days)).to_unix_second()
        }
        return { ..self.now, seconds: add_relative(base, seconds, 1L), }
      }
      Some(Midnight) => {
        let zone = @time_zone.load(fallback_utc=true)
        let today = zone.at_unix(self.now.seconds).to_plain_date()
        zone.at_local(@time.PlainTime::from_second_of_day(0).at_date(today))
      }
      None => {
        let (plain, offset) = calendar_reference(lower[:], self.now.seconds)
        if offset is Some(seconds) {
          return {
            seconds: plain.to_unix_second() - seconds.to_int64(),
            nanoseconds: plain.nanosecond(),
          }
        }
        @time_zone.load(fallback_utc=true).at_local(plain)
      }
    }
    { seconds: instant.to_unix_second(), nanoseconds: instant.nanosecond(), }
  } catch {
    _ =>
      raise ParseError(
        "I cannot figure out how to interpret " +
        @quoting.locale_word(value) +
        " as a date or time",
      )
  }
}
