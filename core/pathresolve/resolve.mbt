///|
pub suberror RealpathError {
  RealpathError(String)
  ReadlinkBoundary(String)
}

///|
pub(all) enum Existence {
  Existing
  AllButLast
  Missing
}

///|
fn slashes(path : String) -> String {
  if @platform.is_windows() {
    path.replace_all(old="\\", new="/")
  } else {
    path
  }
}

///|
fn path_root(path : String) -> String {
  if @platform.is_windows() {
    slashes(@platform.windows_root(path).to_owned())
  } else {
    "/"
  }
}

///|
fn append_path(parent : String, name : StringView) -> String {
  if parent.has_suffix("/") {
    "\{parent}\{name}"
  } else {
    "\{parent}/\{name}"
  }
}

///|
async fn anchor(path : String) -> (String, StringView) {
  let input = slashes(path)
  if @path.Path(path).is_absolute() {
    let root = path_root(input)
    if @platform.is_windows() && root == "/" {
      return (path_root(@fs.realpath(".")), input[1:])
    }
    return (root, input[root.length():])
  }
  if @platform.is_windows() && input.length() >= 2 && input[1] == ':' {
    let drive = @path.Path(input[:2].to_owned()).resolve()
    return (slashes(drive.to_string()), input[2:])
  }
  // The physical working directory is already resolved. Only the operand
  // can introduce a missing component, a link or a non-directory parent.
  (slashes(@fs.realpath(".")), input[:])
}

///|
pub fn error_text(error : Error) -> String {
  match error {
    RealpathError(message) => message
    @os_error.OSError(_) as error if error.is_ENOENT() =>
      "No such file or directory"
    @os_error.OSError(_) as error if error.is_ENOTDIR() => "Not a directory"
    @os_error.OSError(_) as error if error.is_EACCES() => "Permission denied"
    _ => error.to_string()
  }
}

///|
/// Once a component is missing, GNU -sE can still normalize the rest.
/// A parent traversal or a final dot needs an actual directory.
fn lexical_suffix(rest : StringView) -> Bool {
  !rest.trim_end(chars="/").has_suffix("/.") &&
  !rest.split("/").any(part => part == "..")
}

///|
pub async fn resolve_path(
  path : String,
  existence : Existence,
  strip : Bool,
) -> String {
  if path.is_empty() {
    raise RealpathError("No such file or directory")
  }
  let (base, tail) = anchor(path)
  if strip && existence is Missing {
    return @path.Path(append_path(base, tail)).resolve().to_string()
  }
  let last = tail.start_offset() + tail.trim_end(chars="/").length()
  let end_of_path = tail.start_offset() + tail.length()
  let mut current = base
  for part in tail.split("/") {
    if part.is_empty() || part == "." {
      continue
    }
    if part == ".." {
      current = slashes(@path.Path(current).dirname().to_string())
      continue
    }
    // GNU -E permits a missing leaf with trailing slashes, but those same
    // slashes still require an existing leaf to be a directory.
    let end = part.start_offset() + part.length()
    let optional = existence is Missing ||
      (existence is AllButLast && end == last)
    let needs_directory = end < end_of_path && !(existence is Missing)
    let candidate = append_path(current, part)
    let kind = @fs.kind(candidate, follow_symlink=strip) catch {
      @os_error.OSError(_) as error if error.is_ENOENT() ||
        (existence is Missing && error.is_ENOTDIR()) => {
        if !optional {
          guard strip &&
            existence is AllButLast &&
            lexical_suffix(tail[end - tail.start_offset():]) else {
            raise RealpathError("No such file or directory")
          }
          return @path.Path(append_path(base, tail)).resolve().to_string()
        }
        current = candidate
        continue
      }
      error => raise error
    }
    let link = kind is SymLink && !strip
    current = if link {
      slashes(
        @fs.realpath(candidate) catch {
          error => {
            if optional {
              raise ReadlinkBoundary(candidate)
            }
            raise RealpathError(error_text(error))
          }
        },
      )
    } else if !strip && @platform.is_windows() {
      slashes(@fs.realpath(candidate))
    } else {
      candidate
    }
    if needs_directory {
      let target = if link { @fs.kind(current) } else { kind }
      guard target is Directory else { raise RealpathError("Not a directory") }
    }
  }
  @platform.normalize_input_separators(current)
}

///|
pub fn relative_path(
  path : String,
  base : String,
) -> String raise @path.ResolveError {
  let result = @path.Path(path).relative(base=@path.Path(base)).to_string()
  if result.is_empty() {
    "."
  } else {
    result
  }
}

///|
pub fn inside(path : String, base : String) -> Bool {
  let path = if @platform.is_windows() {
    slashes(path).to_lower()
  } else {
    path
  }
  let base = if @platform.is_windows() {
    slashes(base).to_lower()
  } else {
    base
  }
  path.has_prefix(base) &&
  (
    path.length() == base.length() ||
    base.has_suffix("/") ||
    path[base.length()] == '/'
  )
}
