///|
fn not_directory_error(path : String) -> @os_error.OsError {
  let code = if @async.platform is Windows { 267 } else { 20 }
  @os_error.OsError::from_errno(code, context="@dir.remove(): \{path.escape()}")
}

///|
fn probe_path(path : String) -> StringView {
  if @async.platform is Windows {
    return path[:]
  }
  let trimmed = path.trim_end(chars="/")
  if trimmed.is_empty() && !path.is_empty() {
    "/"
  } else {
    trimmed
  }
}

///|
/// The standard remove operation also accepts files. Keep directory-only
/// deletion separate so non-directories are rejected with `NotDirectory`.
pub async fn remove(path : String, recursive~ : Bool = false) -> Unit nocancel {
  @async.protect_from_cancel <| () => {
    let kind = @fs.kind(probe_path(path), follow_symlink=false)
    let allowed = match kind {
      Directory => true
      SymLink if @async.platform is Windows && !recursive =>
        (@fs.kind(path, follow_symlink=true) catch {
          _ => @fs.FileKind::Unknown
        })
        is Directory
      _ => false
    }
    if !allowed {
      raise not_directory_error(path)
    }
  }
  @fs.remove(path, recursive~)
}
