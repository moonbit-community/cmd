///|
priv enum IdentityState {
  Unused
  Deferred
  Identified(@xfs.FileIdentity)
  LookupError(Error)
}

///|
fn require_identity(id : @xfs.FileIdentity?) -> @xfs.FileIdentity raise {
  guard id is Some(identity) else {
    raise @os_error.OSError(@os_error.errno_ENOTSUP, context="file identity")
  }
  identity
}

///|
fn identity_error_message(error : Error) -> String {
  match error {
    @os_error.OSError(code, ..) if code == @os_error.errno_ENOTSUP =>
      "unsupported capability: file identity metadata"
    _ => find_error_message(error)
  }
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

///|
// A directory listing can supply its children's types without a full stat.
// The first evaluated primary needing stat captures the identity. A root,
// a directory or a followed link has already been statted during traversal.
fn Expression::requires_stat(self : Expression) -> Bool {
  match self {
    Empty
    | XKind(_)
    | SameFile(_)
    | Size(_, _, _)
    | TimeAge(_, _)
    | Newer(_, _)
    | Used(_) => true
    Action(Write(_, Formatted(parts))) =>
      parts.any(p => p is Field('s' | 'Y', _, _, _, _, _))
    _ => false
  }
}

///|
async fn Entry::capture_identity(self : Entry) -> Unit {
  self.identity = Identified(
    stat_reference(self.follows_links, follow => {
      path_identity(self.lookup, follow)
    }),
  ) catch {
    err => LookupError(err)
  }
}

///|
async fn Entry::same_file(self : Entry, reference : @xfs.FileIdentity) -> Bool {
  match self.identity {
    Identified(id) => id == reference
    LookupError(error) => {
      self.identity = Deferred
      self.failed = true
      @stdio.stderr.write(
        "find: \{@quoting.locale_word(self.path)}: \{identity_error_message(error)}\n",
      )
      false
    }
    Unused => false
    Deferred => abort("identity was not loaded for -samefile")
  }
}
