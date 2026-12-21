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
pub fn patterns(
  names : ArrayView[String],
  no_wild~ : Bool,
  stop_dirs~ : Bool,
) -> @zip_glob.Patterns {
  // Info-ZIP -nw still interprets '?'. Quote the other metacharacters.
  let literal = no_wild && !names.any(name => name.contains("?"))
  let patterns : ArrayView[String] = if no_wild && !literal {
    names.map(name => {
      name
      .replace_all(old="\\", new="\\\\")
      .replace_all(old="*", new="\\*")
      .replace_all(old="[", new="\\[")
    })
  } else {
    names
  }
  @zip_glob.Patterns::new(patterns, insensitive=false, literal~, stop_dirs~)
}

///|
pub async fn select(
  paths : ArrayView[String],
  recursive~ : Bool,
  junk_paths~ : Bool,
  directories~ : Bool,
  required~ : Bool,
  dates? : DateRange,
  no_wild~ : Bool = false,
  stop_dirs~ : Bool = false,
  recurse_patterns~ : ArrayView[String] = [],
  dos_names~ : Bool = false,
  includes~ : ArrayView[String],
  excludes~ : ArrayView[String],
  warn : async (String) -> Unit,
) -> Array[Entry] {
  let entries = []
  let sources : Map[String, String] = Map([])
  fn filters(names : ArrayView[String]) -> @zip_glob.Patterns {
    patterns(
      if junk_paths {
        names.map(@fsops.basename)
      } else {
        names
      },
      no_wild~,
      stop_dirs~,
    )
  }
  let wanted = filters(includes)
  let omitted = filters(excludes)
  let recursive_names = filters(recurse_patterns)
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
      if !recurse_patterns.is_empty() ||
        !includes.is_empty() ||
        !excludes.is_empty() {
        let bytes = @utf8.encode(full)
        if !recurse_patterns.is_empty() &&
          !recursive_names.matches(bytes) &&
          !recursive_names.matches(@utf8.encode(@fsops.basename(source))) {
          return
        }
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
      let name = if dos_names { dos_name(name) } else { name }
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

///|
fn dos_name(path : String) -> String {
  fn component(text : StringView, limit : Int32) -> String {
    let out = StringBuilder()
    let mut count = 0
    for c in text {
      if count >= limit {
        break
      }
      if c is (' ' | '.') {
        continue
      }
      count += 1
      out.write_char(
        if c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_' | '-') {
          c
        } else {
          '_'
        },
      )
    }
    out.to_string().to_upper()
  }
  path
  .split("/")
  .map(part => {
    if part.rev_split_once(".") is Some((base, ext)) &&
      !base.is_empty() &&
      !ext.is_empty() {
      component(base, 8) + "." + component(ext, 3)
    } else {
      component(part, 8)
    }
  })
  .join("/")
}
