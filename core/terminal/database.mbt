///|
pub(all) suberror TerminalError {
  TerminalError(Int32, String)
}

///|
/// Locate a directory-format ncurses entry. Both character and hexadecimal
/// subdirectories are used by ncurses installations.
pub async fn lookup(specified : String?) -> @terminfo.Entry {
  let name = specified.unwrap_or_else(() => {
    @env.get_env_var("TERM").unwrap_or("")
  })
  guard !name.is_empty() else {
    raise TerminalError(2, "terminal type is required")
  }
  guard name
    .iter()
    .all(ch => {
      ch.is_ascii_alphabetic() ||
      ch.is_ascii_digit() ||
      ch is ('-' | '_' | '.' | '+')
    }) &&
    name != "." &&
    name != ".." else {
    raise TerminalError(3, "invalid terminal type")
  }
  let system = ["/etc/terminfo", "/lib/terminfo", "/usr/share/terminfo"]
  let dirs : Set[String] = Set([])
  if @env.get_env_var("TERMINFO") is Some(path) && !path.is_empty() {
    guard !path.has_prefix("hex:") && !path.has_prefix("b64:") else {
      raise TerminalError(3, "inline terminal databases are unsupported")
    }
    dirs.insert(path)
  }
  if @env.get_env_var("HOME") is Some(home) && !home.is_empty() {
    dirs.insert(home + "/.terminfo")
  }
  if @env.get_env_var("TERMINFO_DIRS") is Some(paths) {
    let separator = if @async.platform is Windows { ";" } else { ":" }
    for path in paths.split(separator) {
      if path.is_empty() {
        for dir in system {
          dirs.insert(dir)
        }
      } else {
        dirs.insert(path.to_owned())
      }
    }
  }
  if !(@async.platform is Windows) {
    for dir in system {
      dirs.insert(dir)
    }
  }
  let first = name.iter().next().unwrap()
  let suffixes = [
    "/" + first.to_string() + "/" + name,
    "/" + first.to_int().to_byte().to_hex() + "/" + name,
  ]
  for dir in dirs {
    for suffix in suffixes {
      let bytes = @fs.read_binary(dir + suffix) catch {
        @os_error.OsError(NotFound, ..) => continue
        @os_error.OsError(NotDirectory, ..) =>
          raise TerminalError(3, "unsupported terminal database " + dir)
        err => raise err
      }
      return decode(bytes) catch {
        _ =>
          raise TerminalError(3, "invalid terminal database entry for " + name)
      }
    }
  }
  raise TerminalError(3, "unknown terminal '" + name + "'")
}

///|
fn output_bytes(data : Bytes) -> Bytes raise {
  if data.find(b"$<") is Some(_) {
    raise TerminalError(4, "capability requires terminal padding")
  }
  data
}

///|
pub fn clear(entry : @terminfo.Entry, keep_scrollback : Bool) -> Bytes raise {
  guard entry.get_str_code("clear") is Some(screen) else {
    raise TerminalError(1, "")
  }
  if !keep_scrollback && entry.get_str("E3") is Some(extra) {
    return output_bytes(screen + extra)
  }
  output_bytes(screen)
}

///|
/// Only string capabilities consume parameters in a chain of tput queries.
pub fn is_string_capability(entry : @terminfo.Entry, name : String) -> Bool {
  standard_strings.contains(name) ||
  entry.ext_strings.contains(name) ||
  entry.ext_canceled_strings.contains(name)
}

///|
pub fn capability(
  entry : @terminfo.Entry,
  name : String,
  args : ArrayView[String],
  explicit_type : Bool,
) -> Bytes raise {
  if name == "clear" && args.is_empty() {
    return clear(entry, false)
  }
  if name == "longname" && args.is_empty() {
    return @utf8.encode(entry.longname())
  }
  if name is ("init" | "reset") {
    raise TerminalError(4, "terminal initialization is unsupported")
  }
  if standard_booleans.contains(name) || entry.ext_booleans.contains(name) {
    guard args.is_empty() else {
      raise TerminalError(2, "boolean capability takes no parameters")
    }
    if entry.get_bool(name) == Some(true) {
      return b""
    }
    raise TerminalError(1, "")
  }
  if standard_numbers.contains(name) || entry.ext_numbers.contains(name) {
    guard args.is_empty() else {
      raise TerminalError(2, "numeric capability takes no parameters")
    }
    if !explicit_type && name is ("cols" | "co" | "lines" | "li") {
      raise TerminalError(
        4, "live terminal dimensions require an explicit -T database query",
      )
    }
    return @utf8.encode(entry.get_num(name).unwrap_or(-1).to_string() + "\n")
  }
  if is_string_capability(entry, name) {
    // The termcap alias dl means dl1. In terminfo dl takes a line count.
    let key = if name == "dl" { "parm_delete_line" } else { name }
    guard entry.get_str(key) is Some(seq) else { raise TerminalError(1, "") }
    if args.is_empty() {
      return output_bytes(seq)
    }
    guard args.length() <= 9 else {
      raise TerminalError(2, "at most nine numeric parameters are supported")
    }
    let values = Array::make(9, 0)
    for i, raw in args {
      values[i] = @string.parse_int(raw) catch {
        _ => raise TerminalError(2, "capability parameters must be integers")
      }
    }
    return output_bytes(@terminfo.tparm(seq, values))
  }
  raise TerminalError(4, "unknown terminfo capability '" + name + "'")
}
