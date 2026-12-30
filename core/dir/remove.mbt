///|
fn not_directory_error(path : String) -> @os_error.OsError {
  let code = if @async.platform is Windows { 267 } else { 20 }
  @os_error.OsError::from_errno(code, context="@dir.remove(): \{path.escape()}")
}

///|
fn probe_path(
  path : String,
  windows~ : Bool = @async.platform is Windows,
) -> StringView {
  let root_length = if windows {
    @platform.windows_root(path[:]).length()
  } else if path.has_prefix("/") {
    1
  } else {
    0
  }
  let end = path
    .trim_end(chars=if windows { "/\\" } else { "/" })
    .length()
    .max(root_length)
  path[:end]
}

///|
/// The standard remove operation also accepts files. Keep directory-only
/// deletion separate so non-directories are rejected with `NotDirectory`.
pub async fn remove(path : String, recursive~ : Bool = false) -> Unit nocancel {
  @async.protect_from_cancel <| () => {
    let probe = probe_path(path)
    let kind = @fs.kind(probe, follow_symlink=false)
    let allowed = match kind {
      Directory => true
      SymLink if @async.platform is Windows && !recursive =>
        try (@fs.kind(probe, follow_symlink=true) is Directory) catch {
          @os_error.OsError(NotFound, ..) => true
          _ => false
        }
      _ => false
    }
    if !allowed {
      raise not_directory_error(path)
    }
  }
  @fs.remove(path, recursive~)
}
