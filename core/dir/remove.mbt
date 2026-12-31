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
    if @async.platform is Windows {
      let probe = probe_path(path, windows=true)
      let kind = @fs.kind(probe, follow_symlink=false)
      let allowed = match kind {
        Directory => true
        SymLink if !recursive =>
          // Only allow links whose resolved target is an existing directory;
          // treating NotFound as allowed would let `@fs.remove` delete a
          // dangling file symlink because `core/async/fs` has no
          // directory-only `rmdir` primitive.
          try (@fs.kind(probe, follow_symlink=true) is Directory) catch {
            _ => false
          }
        _ => false
      }
      if !allowed {
        raise not_directory_error(path)
      }
    } else {
      // Probe the original path first so POSIX trailing-slash resolution
      // preserves `NotFound` for dangling symlinks like `dangling/` (and
      // `NotDirectory` for `file/`), then verify the unslashed entry is not a
      // symlink to a directory (`link/`).
      let kind = @fs.kind(path, follow_symlink=false)
      if !(kind is Directory) {
        raise not_directory_error(path)
      }
      let probe = probe_path(path, windows=false)
      if probe != path[:] &&
        !(@fs.kind(probe, follow_symlink=false) is Directory) {
        raise not_directory_error(path)
      }
    }
  }
  @fs.remove(path, recursive~)
}
