///|
pub(all) suberror InputError {
  Missing(String)
  Duplicate(String, String, String)
}

///|
pub(all) struct Entry {
  source : String
  name : String
  directory : Bool
}

///|
pub fn dos_day(year : Int32, month : Int32, day : Int32) -> Int32 {
  if year < 1980 {
    33
  } else {
    ((year - 1980) << 9) | (month << 5) | day
  }
}

///|
pub fn dos_timestamp(
  zone : @time_zone.Zone,
  seconds : Int64,
) -> (Int32, Int32) raise {
  // DOS timestamps round up to even seconds, possibly into the next day.
  let date = zone.at_unix(seconds + (seconds & 1L))
  if date.year() < 1980 {
    (33, 0)
  } else if date.year() > 2107 {
    (0xff9f, 0xbf7d)
  } else {
    (
      dos_day(date.year(), date.month(), date.day()),
      (date.hour() << 11) | (date.minute() << 5) | (date.second() / 2),
    )
  }
}

///|
pub(all) struct DateRange {
  zone : @time_zone.Zone
  first : Int32
  before : Int32
}

///|
pub async fn select(
  paths : ArrayView[String],
  recursive~ : Bool,
  junk_paths~ : Bool,
  directories~ : Bool,
  required~ : Bool,
  dates? : DateRange,
  includes~ : ArrayView[String],
  excludes~ : ArrayView[String],
  warn : async (String) -> Unit,
) -> Array[Entry] {
  let entries = []
  let sources : Map[String, String] = Map([])
  fn patterns(names : ArrayView[String]) -> @zip_glob.Patterns {
    if junk_paths {
      @zip_glob.Patterns::new(names.map(@fsops.basename), insensitive=false)
    } else {
      @zip_glob.Patterns::new(names, insensitive=false)
    }
  }
  let wanted = patterns(includes)
  let omitted = patterns(excludes)
  @archivefs.walk(
    paths,
    recursive~,
    sort_children=false,
    missing=path => {
      warn("name not matched: " + path)
      if required {
        raise Missing(path)
      }
    },
    (source, kind) => {
      let directory = kind is Directory
      if directory && (!directories || junk_paths || source == ".") {
        return
      }
      let full = if directory { source + "/" } else { source }
      if !includes.is_empty() || !excludes.is_empty() {
        let bytes = @utf8.encode(full)
        if (!includes.is_empty() && !wanted.matches(bytes)) ||
          omitted.matches(bytes) {
          return
        }
      }
      if dates is Some(range) {
        let mtime = @fs.mtime(source, follow_symlink=false)
        let (day, _) = dos_timestamp(range.zone, mtime.sec())
        if day < range.first || day >= range.before {
          return
        }
      }
      let name = if junk_paths { @fsops.basename(source) } else { full }
      if sources.get(name) is Some(previous) {
        raise Duplicate(previous, source, name)
      }
      sources[name] = source
      entries.push({ source, name, directory, })
    },
  )
  entries
}

///|
pub async fn Entry::size(self : Entry) -> UInt64 {
  if self.directory {
    0UL
  } else {
    @fs.file_size(self.source).reinterpret_as_uint64()
  }
}
