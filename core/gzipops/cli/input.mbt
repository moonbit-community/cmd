///|
fn compression_suffix(path : String, suffix : String) -> String? {
  fn matches(ending : String) -> Bool {
    let start = path.length() - ending.length()
    start > 0 &&
    path[start - 1] != '/' &&
    !(path[start - 1] == '\\' && @platform.is_windows()) &&
    path[start:].equal_ignore_ascii_case(ending[:])
  }
  let known = [".gz", ".z", ".taz", ".tgz", "-gz", "-z", "_z"]
  let custom = matches(suffix)
  if custom &&
    !known.any(ending => {
      ending.length() > suffix.length() && ending.has_suffix(suffix)
    }) {
    return Some(suffix)
  }
  for ending in known {
    if matches(ending) {
      return Some(ending)
    }
  }
  if custom {
    Some(suffix)
  } else {
    None
  }
}

///|
priv suberror InputError {
  InputError(String)
}

///|
fn io_reason(cause : Error) -> String {
  match cause {
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    cause => cause.to_string()
  }
}

///|
// UTF-8 takes between one and three bytes per UTF-16 code unit. Most paths
// can be checked without encoding them.
fn reaches_path_limit(first : String, second : String, limit : Int32) -> Bool {
  let units = first.length() + second.length()
  units >= limit ||
  (
    units >= (limit + 2) / 3 &&
    @utf8.encode(first).length() + @utf8.encode(second).length() >= limit
  )
}

///|
async fn open_input(
  path : String,
  decompress : Bool,
  suffix : String,
) -> (String, @fs.File) {
  if reaches_path_limit(path, "", 1023) {
    raise InputError("\{path}: file name too long")
  }
  try @fs.open(path, mode=ReadOnly) catch {
    @os_error.OsError(NotFound, ..) as err if decompress &&
      compression_suffix(path, suffix) is None => {
      let endings = [".gz", ".z", "-z", ".Z"]
      if suffix != ".gz" {
        endings.insert(0, suffix)
      }
      for ending in endings {
        if reaches_path_limit(path, ending, 1024) {
          raise InputError("\{path}: file name too long")
        }
        let candidate = path + ending
        let file = @fs.open(candidate, mode=ReadOnly) catch {
          @os_error.OsError(NotFound, ..) => continue
          cause => raise InputError("\{candidate}: \{io_reason(cause)}")
        }
        return (candidate, file)
      }
      raise InputError("\{path}\{suffix}: \{io_reason(err)}")
    }
    err => raise InputError("\{path}: \{io_reason(err)}")
  } noraise {
    file => (path, file)
  }
}

///|
priv enum InputPath {
  Operand(String)
  Entry(String, String)
}

///|
fn InputPath::path(self : InputPath, windows : Bool) -> String raise InputError {
  match self {
    Operand(path) => path
    Entry(parent, name) => {
      if reaches_path_limit(parent, name, 1022) {
        raise InputError("\{parent}/\{name}: pathname too long")
      }
      if parent.has_suffix("/") || (windows && parent.has_suffix("\\")) {
        parent + name
      } else {
        parent + "/" + name
      }
    }
  }
}
