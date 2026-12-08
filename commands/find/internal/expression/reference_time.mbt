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
  guard text.length() <= 3 else { return None }
  let name = text.to_owned().to_upper()
  if name is ("Z" | "UTC" | "UT" | "GMT") {
    return Some(0)
  }
  guard name.length() == 1 else { return None }
  let hour = match name[0] {
    'A'..<='I' => name[0].to_int() - 64
    'K'..<='M' => name[0].to_int() - 65
    'N'..<='Y' => 77 - name[0].to_int()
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
fn calendar_reference(text : StringView) -> (@time.PlainDateTime, Int32?) raise {
  let (year, month, day, tail) = lexmatch text with longest {
    (re"^[0-9]{4}" as y) +
    re"-" +
    (re"[0-9]{1,2}" as m) +
    re"-" +
    (re"[0-9]{1,2}" as d) +
    (re"(.|\n)*$" as tail) => (y, m, d, tail)
    (re"^[0-9]{4}" as y) + (re"[0-9]{2}" as m) + (re"[0-9]{2}$" as d) =>
      (y, m, d, ""[:])
    _ => fail("invalid calendar date")
  }
  if !tail.is_empty() && tail[0] is ('0'..<='9' | ':' | ',' | '.') {
    fail("missing date and time separator")
  }
  let tail = tail.trim_start(chars=DATE_SPACE)
  let after_t = tail.has_prefix("T") || tail.has_prefix("t")
  let tail = if after_t { tail[1:].trim_start(chars=DATE_SPACE) } else { tail }
  let mut end = 0
  while end < tail.length() && tail[end] is ('0'..<='9' | ':' | '.' | ',') {
    end += 1
  }
  guard !after_t || end > 0 else { fail("missing clock time") }
  let zone = zone_seconds(tail[end:], has_time=end > 0)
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
    re"^$" => ("0"[:], "0"[:], "0"[:], ""[:])
    _ => fail("invalid clock time")
  }
  let hour = @string.parse_int(h, radix=10)
  guard hour < 24 else { fail("invalid hour") }
  let plain = @time.PlainDateTime::of(
    @string.parse_int(year),
    @string.parse_int(month),
    @string.parse_int(day),
    hour~,
    minute=@string.parse_int(m, radix=10),
    second=@string.parse_int(s, radix=10),
    nanosecond=fraction_ns(frac),
  )
  (plain, zone)
}

///|
priv enum RelativeTime {
  Midnight
  Days(Int64)
  Seconds(Int64)
}

///|
fn relative_time(text : StringView) -> RelativeTime? raise {
  match text {
    "" | "j" => return Some(Midnight)
    "now" | "today" => return Some(Seconds(0L))
    "tomorrow" => return Some(Days(1L))
    "yesterday" => return Some(Days(-1L))
    _ => ()
  }
  lexmatch text with longest {
    (re"^[+\-]?[0-9]+" as number) +
    re"[[:space:]]+" +
    (re"(weeks?|days?|hours?|min(ute)?s?|sec(ond)?s?)" as unit) +
    (re"([[:space:]]+ago)?$" as past) => {
      let count = @string.parse_int64(number, radix=10)
      let count = if past.is_empty() {
        count
      } else {
        guard count != -9223372036854775808L else {
          fail("relative time out of range")
        }
        -count
      }
      let (factor, calendar) = match unit[0] {
        'w' => (7L, true)
        'd' => (1L, true)
        'h' => (3600L, false)
        'm' => (60L, false)
        _ => (1L, false)
      }
      guard count >= -9223372036854775808L / factor &&
        count <= 9223372036854775807L / factor else {
        fail("relative time out of range")
      }
      let delta = count * factor
      Some(if calendar { Days(delta) } else { Seconds(delta) })
    }
    _ => None
  }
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
    let instant = match relative_time(text.to_owned().to_lower()[:]) {
      Some(Seconds(delta)) => {
        let now = self.now.seconds
        guard (delta <= 0L || now <= 9223372036854775807L - delta) &&
          (delta >= 0L || now >= -9223372036854775808L - delta) else {
          fail("relative time out of range")
        }
        return { ..self.now, seconds: now + delta, }
      }
      Some(shift) => {
        let zone = @time_zone.load(fallback_utc=true)
        let current = zone
          .at_unix(self.now.seconds, nanosecond=self.now.nanoseconds)
          .to_plain_date_time()
        let civil = if shift is Days(days) {
          current.add_days(days)
        } else {
          @time.PlainTime::from_second_of_day(0).at_date(
            current.to_plain_date(),
          )
        }
        zone.at_local(civil)
      }
      None => {
        let (plain, offset) = calendar_reference(text)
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
