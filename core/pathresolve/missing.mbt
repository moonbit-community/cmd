///|
/// Windows can return a single path-not-found error for a missing component
/// and a non-directory parent. Inspect parents only after the lookup failed.
pub async fn missing_reason(path : String) -> String noraise {
  if @platform.is_windows() && non_directory_parent(path) {
    "Not a directory"
  } else {
    "No such file or directory"
  }
}

///|
async fn non_directory_parent(path : String) -> Bool noraise {
  let name = @platform.normalize_input_separators(path)
  let trimmed = name.trim_end(chars=@path.sep.to_string())
  let mut parent = if trimmed.length() == name.length() {
    @path.Path(name).dirname()
  } else {
    @path.Path(trimmed.to_owned())
  }
  while parent.0 != "" {
    try @fs.kind(parent.0) catch {
      @os_error.OSError(_) as error if error.is_ENOENT() => ()
      @os_error.OSError(_) as error => return error.is_ENOTDIR()
      _ => return false
    } noraise {
      kind => return !(kind is Directory)
    }
    let next = parent.dirname()
    if next == parent {
      break
    }
    parent = next
  }
  false
}
