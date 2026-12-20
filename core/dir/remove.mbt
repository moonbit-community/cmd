///|
/// The standard remove operation also accepts files. Keep directory-only
/// deletion separate and translate its errors at this boundary.
pub async fn remove(path : String, recursive~ : Bool = false) -> Unit nocancel {
  @fs.rmdir(path, recursive~) catch {
    @legacy_error.OSError(code, context~) =>
      raise @os_error.OsError::from_errno(code, context~)
    error => raise error
  }
}
