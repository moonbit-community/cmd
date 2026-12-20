///|
/// Atomically create the first unoccupied numbered sibling and return its path
/// and open handle. The original path is attempted first, followed by `.1`,
/// `.2`, and so on. Commands retain ownership of whether this naming rule is
/// appropriate for their upstream.
async fn open_unique_numbered_output(path : String) -> (String, @fs.File) {
  let path = @platform.normalize_input_separators(path)
  for suffix = 0; ; suffix = suffix + 1 {
    let candidate = if suffix == 0 {
      path
    } else {
      path + "." + suffix.to_string()
    }
    let file = @fsops.open_output(candidate, CreateNew) catch {
      @os_error.OsError(AlreadyExists, ..) => continue
      err => raise err
    }
    return (candidate, file)
  }
}
