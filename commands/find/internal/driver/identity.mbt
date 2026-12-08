///|
fn require_identity(id : @xfs.FileIdentity?) -> @xfs.FileIdentity raise {
  guard id is Some(identity) else {
    raise @os_error.OSError(@os_error.errno_ENOTSUP, context="file identity")
  }
  identity
}

///|
async fn path_identity(path : String, follow : Bool) -> @xfs.FileIdentity {
  let id = @xfs.identity(path, follow_symlink=follow) catch {
    @xfs.IOError(_) as err => {
      // x/fs returns a text error. An ongoing lookup failure has a typed OS
      // error, including ENOENT/ENOTDIR for dangling-reference fallback.
      ignore(@fs.kind(path, follow_symlink=follow))
      raise err
    }
  }
  require_identity(id)
}

///|
async fn reference_identity(
  path : String,
  follow : Bool,
  pins : Array[@xfs.File],
) -> @xfs.FileIdentity {
  let lookup = find_lookup_path(path)
  let (kind, dereference) = stat_reference(follow, dereference => {
    (@fs.kind(lookup, follow_symlink=dereference), dereference)
  })
  let id = path_identity(lookup, dereference)
  if !(kind is (Regular | Directory)) {
    return id
  }
  // An open reference prevents ID reuse after deletion. An unreadable
  // reference can still be compared by its stat identity.
  let file = @xfs.open(lookup, mode=ReadOnly) catch {
    @file_error.OsError(_) => return id
    err => raise err
  }
  errdefer file.close()
  let current = stat_reference(follow, dereference => {
    path_identity(lookup, dereference)
  })
  if file.identity() == Some(current) {
    pins.push(file)
  } else {
    file.close()
  }
  current
}
