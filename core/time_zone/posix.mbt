///|
priv enum TransitionDay {
  Month(Int32, Int32, Int32)
  Julian(Int32)
  Ordinal(Int32)
}

///|
priv struct Rule {
  day : TransitionDay
  seconds : Int32
}

///|
priv struct Daylight {
  offset : Offset
  start : Rule
  end : Rule
}

///|
priv struct Rules {
  standard : Offset
  daylight : Daylight?
}

///|
priv struct Cursor {
  source : String
  mut index : Int32
}

///|
fn Cursor::number(self : Cursor) -> Int32 raise {
  let start = self.index
  while self.index < self.source.length() &&
        self.source[self.index] is ('0'..<='9') {
    self.index += 1
  }
  guard self.index > start else { fail("invalid POSIX timezone number") }
  @string.parse_int(self.source[start:self.index], radix=10)
}

///|
fn Cursor::take(self : Cursor, value : UInt16) -> Bool {
  if self.index < self.source.length() && self.source[self.index] == value {
    self.index += 1
    true
  } else {
    false
  }
}

///|
fn Cursor::name(self : Cursor) -> String raise {
  let quoted = self.take('<')
  let start = self.index
  while self.index < self.source.length() &&
        (
          self.source[self.index] is ('A'..<='Z' | 'a'..<='z') ||
          (quoted && self.source[self.index] is ('0'..<='9' | '+' | '-'))
        ) {
    self.index += 1
  }
  let name = self.source[start:self.index].to_owned()
  guard name.length() >= 3 && (!quoted || self.take('>')) else {
    fail("invalid POSIX timezone name")
  }
  name
}

///|
fn Cursor::clock(self : Cursor, maximum_hour : Int32) -> Int32 raise {
  let sign = if self.take('-') {
    -1
  } else {
    ignore(self.take('+'))
    1
  }
  let hours = self.number()
  let minutes = if self.take(':') { self.number() } else { 0 }
  let seconds = if self.take(':') { self.number() } else { 0 }
  guard hours <= maximum_hour && minutes < 60 && seconds < 60 else {
    fail("invalid POSIX timezone offset")
  }
  sign * (hours * 3600 + minutes * 60 + seconds)
}

///|
fn Cursor::rule(self : Cursor) -> Rule raise {
  let day = if self.take('M') {
    let month = self.number()
    guard self.take('.') else { fail("invalid timezone transition") }
    let week = self.number()
    guard self.take('.') else { fail("invalid timezone transition") }
    let weekday = self.number()
    guard month >= 1 && month <= 12 && week >= 1 && week <= 5 && weekday <= 6 else {
      fail("invalid timezone transition")
    }
    Month(month, week, weekday)
  } else if self.take('J') {
    let day = self.number()
    guard day >= 1 && day <= 365 else {
      fail("invalid timezone transition day")
    }
    Julian(day)
  } else {
    let day = self.number()
    guard day <= 365 else { fail("invalid timezone transition day") }
    Ordinal(day)
  }
  { day, seconds: if self.take('/') { self.clock(167) } else { 7200 }, }
}

///|
fn parse_rules(
  text : String,
  allow_missing_dates~ : Bool = false,
) -> Rules raise {
  let parser = { source: text, index: 0, }
  let name = parser.name()
  let seconds = -parser.clock(24)
  let standard = Offset::new(seconds, name)
  if parser.index == text.length() {
    return { standard, daylight: None, }
  }
  let name = parser.name()
  let seconds = if parser.index < text.length() && text[parser.index] != ',' {
    -parser.clock(24)
  } else {
    seconds + 3600
  }
  let offset = Offset::new(seconds, name, dst=true)
  let (start, end) = if allow_missing_dates && parser.index == text.length() {
    // glibc fallback when the host has no posixrules file.
    (
      { day: Month(3, 2, 0), seconds: 7200, },
      { day: Month(11, 1, 0), seconds: 7200, },
    )
  } else {
    guard parser.take(',') else {
      fail("POSIX DST timezone requires explicit transition rules")
    }
    let start = parser.rule()
    guard parser.take(',') else { fail("missing POSIX DST end rule") }
    let end = parser.rule()
    guard parser.index == text.length() else {
      fail("unsupported POSIX timezone suffix")
    }
    (start, end)
  }
  { standard, daylight: Some({ offset, start, end, }), }
}

///|
/// Sunday is zero. The Unix epoch began on Thursday.
fn weekday(date : @time.PlainDate) -> Int32 {
  ((date.to_unix_day() + 4L) % 7L + 7L).to_int() % 7
}

///|
fn Rule::transition(self : Rule, year : Int32, offset : Int32) -> Int64 raise {
  let day = match self.day {
    Month(month, week, target) => {
      let first = @time.PlainDate::of(year, month, 1)
      let n = (target - weekday(first) + 7) % 7 + (week - 1) * 7
      let index = if n >= first.days_in_month() { n - 7 } else { n }
      first.to_unix_day() + index.to_int64()
    }
    Julian(n) => {
      let first = @time.PlainDate::of(year, 1, 1)
      let leap = if n >= 60 && first.in_leap_year() { 1 } else { 0 }
      first.to_unix_day() + (n - 1 + leap).to_int64()
    }
    Ordinal(n) => @time.PlainDate::of(year, 1, 1).to_unix_day() + n.to_int64()
  }
  day * 86400L + (self.seconds - offset).to_int64()
}

///|
fn Rules::offset(self : Rules, instant : Int64) -> Offset raise {
  guard self.daylight is Some(season) else { return self.standard }
  // Gregorian weekdays repeat every 400 years. Evaluate only the rule in a
  // representative cycle so adjacent years never leave x/time's date range.
  let second = instant % (146097L * 86400L)
  let year = @time.unix(second).year()
  // Signed clocks can move a December start into January, or an end into
  // the year after the next. Overlapping seasons have no standard-time gap.
  for y in (year + 1)>=..(year - 2) {
    let start = season.start.transition(y, self.standard.seconds)
    if start > second {
      continue
    }
    let mut end_year = y
    let mut end = season.end.transition(y, season.offset.seconds)
    while end <= start {
      end_year += 1
      end = season.end.transition(end_year, season.offset.seconds)
    }
    if second < end {
      return season.offset
    }
    break
  }
  self.standard
}
