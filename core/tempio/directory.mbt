///|
pub suberror TemporaryError {
  TemporaryError(String)
}

///|
/// An exclusively created temporary directory. Close files before `close`.
/// Cleanup errors propagate; callers explicitly choose their error precedence.
struct Directory {
  path : String
  mut state : State
}

///|
priv enum State {
  Open(@xfs.FileIdentity?)
  Closed
}

///|
pub async fn Directory::new(
  prefix~ : String,
  parent~ : String? = None,
) -> Directory {
  guard !prefix.contains("/") && !prefix.contains("\\") else {
    raise TemporaryError("temporary prefix must be a file name")
  }
  let path = match parent {
    None => @fs.tmpdir(prefix~)
    Some(parent) => create_in(parent, prefix)
  }
  errdefer @legacy_fs.rmdir(path)
  { path, state: Open(@xfs.identity(path, follow_symlink=false)), }
}

///|
async fn create_in(parent : String, prefix : String) -> String {
  for _ in 0..<32 {
    let random = match @env.rand(16) {
      Some(bytes) => @hex.encode(bytes[:])
      None => raise TemporaryError("secure random source is unavailable")
    }
    let path = parent + "/" + prefix + random
    try @fs.mkdir(path, permission=0o700) catch {
      @os_error.OsError(AlreadyExists, ..) => ()
      error => raise error
    } noraise {
      _ => return path
    }
  }
  raise TemporaryError("cannot create an exclusive temporary directory")
}

///|
pub fn Directory::path(self : Directory) -> String {
  self.path
}

///|
/// Idempotent after success. A failed cleanup remains retryable.
pub async fn Directory::close(self : Directory) -> Unit nocancel {
  guard self.state is Open(identity) else { return }
  // The removal API opens the path again. As with other staged writes, the
  // caller must control the parent until removal finishes.
  let same = match identity {
    Some(_) => @xfs.identity(self.path, follow_symlink=false) == identity
    None => @xfs.kind(self.path, follow_symlink=false) is Directory
  }
  guard same else { raise TemporaryError("temporary directory was replaced") }
  @legacy_fs.rmdir(self.path, recursive=true)
  self.state = Closed
}
