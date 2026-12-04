///|
pub fn remote_filename(url : String) -> String? raise {
  let path = if url.length() >= 5 && url[:5].to_lower() == "file:" {
    local_url_path(url).to_owned()
  } else {
    @netops.parse_absolute_url(url).path
  }
  let path = @netops.remove_dot_segments(path, encoded_dots=true).trim_end(
    chars="/\\",
  )
  if path.is_empty() {
    return None
  }
  let start = path
    .rev_find("/")
    .unwrap_or(-1)
    .max(path.rev_find("\\").unwrap_or(-1)) +
    1
  let name = path[start:].to_owned()
  Some(if @async.platform is Windows { windows_filename(name) } else { name })
}

///|
fn windows_filename(name : String) -> String {
  let cleaned = StringBuilder()
  for c in name {
    cleaned.write_char(
      if c < ' ' || c is ('|' | '<' | '>' | '"' | '?' | '*' | ':' | '/' | '\\') {
        '_'
      } else {
        c
      },
    )
  }
  let trimmed = cleaned.to_string().trim_end(chars=" .")
  let dot = trimmed.find(".").unwrap_or(trimmed.length())
  let stem = trimmed[:dot].trim_end(chars=" ").to_upper()
  let device = stem
    is ("CON" | "PRN" | "AUX" | "NUL" | "CLOCK$" | "COM" | "LPT") ||
    (
      stem.length() == 4 &&
      (stem.has_prefix("COM") || stem.has_prefix("LPT")) &&
      stem[3] is ('1'..<='9')
    )
  if !device {
    return trimmed.to_owned()
  }
  if dot == trimmed.length() {
    "_" + trimmed.to_owned()
  } else {
    trimmed[:dot].to_owned() + "_" + trimmed[dot + 1:].to_owned()
  }
}
