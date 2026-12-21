///|
/// Timezone selected from TZ or a caller-readable TZif file. Released x/time
/// handles compatible TZif conversion; POSIX and legacy input rules stay local.
pub struct Zone {
  priv implementation : Implementation
}

///|
priv enum Implementation {
  Tzif(@time.Zone)
  Compatible(Compatibility)
}

///|
/// Resolve a fixed zone once. A legacy file may include an out-of-range
/// offset that must only fail when a conversion actually selects it.
priv struct Offset {
  seconds : Int32
  name : String
  zone : Result[@time.Zone, Error]
}

///|
fn Offset::new(seconds : Int32, name : String, dst~ : Bool = false) -> Offset {
  let zone = Ok(@time.fixed_zone(name, seconds, abbrev=name, dst~)) catch {
    error => Err(error)
  }
  { seconds, name, zone, }
}

///|
priv struct Compatibility {
  types : Array[Offset]
  transitions : Array[(Int64, Int32)]
  future : Rules?
}

///|
fn from_rules(rules : Rules) -> Zone {
  { implementation: Compatible(Compatibility::new([], [], Some(rules))), }
}

///|
fn Compatibility::new(
  types : Array[Offset],
  transitions : Array[(Int64, Int32)],
  future : Rules?,
) -> Compatibility {
  // Footer offsets also participate in wall-time resolution. Append after
  // validating the history so its type indices keep their original meaning.
  if future is Some(rules) {
    types.push(rules.standard)
    if rules.daylight is Some(season) {
      types.push(season.offset)
    }
  }
  { types, transitions, future, }
}

///|
fn fixed(name : String) -> Zone {
  from_rules({ standard: Offset::new(0, name), daylight: None, })
}

///|
pub async fn load(utc~ : Bool = false, fallback_utc~ : Bool = false) -> Zone {
  if utc {
    return fixed("UTC")
  }
  let tz = @env.get_env_var("TZ")
  match tz {
    Some("" | "UTC" | "UTC0") => return fixed("UTC")
    Some("GMT" | "GMT0") => return fixed("GMT")
    _ => ()
  }
  let name = tz.unwrap_or(":/etc/localtime")
  let forced = name.has_prefix(":")
  let name = if forced { name[1:].to_owned() } else { name }
  let is_path = name.has_prefix("/") ||
    name.contains("\\") ||
    (name.length() > 1 && name[1] == ':')
  // '<', '>' and ':' are invalid filename characters on Windows. Explicit
  // paths and a leading ':' must still go through the filesystem.
  if @async.platform is Windows &&
    !forced &&
    !is_path &&
    name.iter().any(c => c is ('<' | '>' | ':')) {
    return from_rules(parse_rules(name))
  }
  let directory = @env.get_env_var("TZDIR").unwrap_or("/usr/share/zoneinfo")
  let file = if is_path { name } else { directory + "/" + name }
  try @fs.read_binary(file) catch {
    @os_error.OsError(NotFound, ..) => ()
    error => raise error
  } noraise {
    data => return decode(data)
  }
  if tz is None {
    if fallback_utc || @async.platform is Linux {
      return fixed("UTC")
    }
    fail("local timezone database unavailable; set TZ or use -u")
  }
  let implicit = @async.platform is Linux && !name.contains(",")
  let rules = parse_rules(name, allow_missing_dates=implicit)
  if implicit &&
    rules.daylight is Some(_) &&
    @fs.exists(directory + "/posixrules") {
    fail(
      "POSIX DST timezone requires explicit transition rules when the host provides a separate posixrules file",
    )
  }
  from_rules(rules)
}

///|
fn Compatibility::offset(self : Compatibility, seconds : Int64) -> Offset raise {
  if self.future is Some(rules) &&
    (
      self.transitions.is_empty() ||
      seconds > self.transitions[self.transitions.length() - 1].0
    ) {
    return rules.offset(seconds)
  }
  let index = match
    self.transitions.binary_search_by(t => t.0.compare(seconds)) {
    Ok(i) => self.transitions[i].1
    Err(0) => 0
    Err(i) => self.transitions[i - 1].1
  }
  self.types[index]
}

///|
pub fn Zone::at_unix(
  self : Zone,
  seconds : Int64,
  nanosecond~ : Int32 = 0,
) -> @time.ZonedDateTime raise {
  match self.implementation {
    Tzif(zone) => @time.unix(seconds, nanosecond~, zone~)
    Compatible(zone) => zone.offset(seconds).at_unix(seconds, nanosecond)
  }
}

///|
fn Offset::at_unix(
  self : Offset,
  seconds : Int64,
  nanosecond : Int32,
) -> @time.ZonedDateTime raise {
  match self.zone {
    Ok(zone) => @time.unix(seconds, nanosecond~, zone~)
    Err(error) => raise error
  }
}

///|
/// Preserve abbreviations even at zero offset. The public TZif loader retains
/// this metadata; the fixed-zone constructor used by POSIX rules does not.
pub fn Zone::abbreviation(self : Zone, seconds : Int64) -> String raise {
  match self.implementation {
    Tzif(zone) => @time.unix(seconds, zone~).offset().abbreviation()
    Compatible(zone) => zone.offset(seconds).name
  }
}

///|
pub fn Zone::at_local(
  self : Zone,
  plain : @time.PlainDateTime,
) -> @time.ZonedDateTime raise {
  match self.implementation {
    Tzif(zone) =>
      @time.ZonedDateTime::from_plain(plain, zone~, disambiguation=@time.Reject) catch {
        Failure::Failure(message) if message.has_suffix("Ambiguous local time") =>
          fail("ambiguous local time; use @SECONDS")
        Failure::Failure(message) if message.has_suffix(
            "Nonexistent local time",
          ) => fail("invalid local time in timezone")
        error => raise error
      }
    Compatible(zone) => zone.at_local(plain)
  }
}

///|
fn Compatibility::at_local(
  self : Compatibility,
  plain : @time.PlainDateTime,
) -> @time.ZonedDateTime raise {
  let wall = plain.to_unix_second()
  let mut found : Offset? = None
  for candidate in self.types {
    // Each possible offset gives one UTC candidate. Only the active offset
    // at that instant can map it back to this wall time.
    let actual = self.offset(wall - candidate.seconds.to_int64())
    if actual.seconds != candidate.seconds {
      continue
    }
    if found is Some(previous) && previous.seconds != actual.seconds {
      fail("ambiguous local time; use @SECONDS")
    }
    found = Some(actual)
  }
  guard found is Some(offset) else { fail("invalid local time in timezone") }
  offset.at_unix(wall - offset.seconds.to_int64(), plain.nanosecond())
}
