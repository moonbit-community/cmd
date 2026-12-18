///|
#derive(Eq)
priv enum IndicatorStyle {
  NoIndicators
  DirectorySlashes
  FileTypes
  Classify
}

///|
priv struct NamePattern {
  glob : @fswalk.Glob
  leading_dot : Bool
}

///|
fn NamePattern::compile(pattern : String) -> NamePattern {
  {
    glob: @fswalk.Glob::compile(pattern),
    leading_dot: pattern.has_prefix(".") || pattern.has_prefix("\\."),
  }
}

///|
fn NamePattern::matches(self : NamePattern, name : String) -> Bool {
  (!name.has_prefix(".") || self.leading_dot) && self.glob.matches(name)
}

///|
fn extension(name : String) -> String {
  match name.rev_find(".") {
    Some(offset) => name[offset:].to_owned()
    None => ""
  }
}

///|
let format_names : Array[String] = [
  "verbose", "long", "commas", "horizontal", "across", "vertical", "single-column",
]

///|
fn selected_layout(parsed : @args.ParsedArgs) -> Layout? {
  let mut layout : Layout? = Some(Lines)
  let formats = parsed.values("format")
  let mut index = 0
  for name in parsed.order {
    match name {
      "one" => if layout is Some(_) { layout = Some(Lines) }
      "columns" => layout = Some(Columns)
      "across" => layout = Some(Across)
      "commas" => layout = Some(Commas)
      "long"
      | "dired"
      | "omit-owner"
      | "omit-group"
      | "numeric-uid-gid"
      | "full-time" => layout = None
      "format" => {
        layout = match choice(formats[index], format_names) {
          Some("long" | "verbose") => None
          Some("horizontal" | "across") => Some(Across)
          Some("vertical") => Some(Columns)
          Some("commas") => Some(Commas)
          _ => Some(Lines)
        }
        index += 1
      }
      _ => ()
    }
  }
  layout
}

///|
let sort_names : Array[String] = [
  "none", "size", "time", "version", "extension", "name", "width",
]

///|
let indicator_names : Array[String] = ["none", "slash", "file-type", "classify"]

///|
fn choice(value : String, names : Array[String]) -> String? {
  if names.contains(value) {
    return Some(value)
  }
  let matches = names.filter(n => n.has_prefix(value))
  if matches is [only] {
    Some(only)
  } else {
    None
  }
}

///|
fn selected_sort(parsed : @args.ParsedArgs) -> SortMode {
  match
    parsed.last_occurrence([
      "sort-time", "sort-size", "sort-extension", "version-sort", "unsorted", "unsorted-all",
      "sort",
    ]) {
    Some("sort-time") => SortByTime
    Some("sort-size") => SortBySize
    Some("sort-extension") => SortByExtension
    Some("version-sort") => SortByVersion
    Some("unsorted" | "unsorted-all") => DirectoryOrder
    Some("sort") =>
      match choice(parsed.last_value("sort").unwrap(), sort_names) {
        Some("size") => SortBySize
        Some("time") => SortByTime
        Some("version") => SortByVersion
        Some("extension") => SortByExtension
        Some("none") => DirectoryOrder
        Some("width") => SortByWidth
        _ => SortByName
      }
    _ =>
      if parsed.last_occurrence(["access-time", "change-time", "time"])
        is Some(_) {
        SortByTime
      } else {
        SortByName
      }
  }
}

///|
fn selected_indicator(parsed : @args.ParsedArgs) -> IndicatorStyle {
  match
    parsed.last_occurrence(["classify", "slash", "file-type", "indicator-style"]) {
    Some("classify") => Classify
    Some("slash") => DirectorySlashes
    Some("file-type") => FileTypes
    Some("indicator-style") =>
      match
        choice(parsed.last_value("indicator-style").unwrap(), indicator_names) {
        Some("slash") => DirectorySlashes
        Some("file-type") => FileTypes
        Some("classify") => Classify
        _ => NoIndicators
      }
    _ => NoIndicators
  }
}
