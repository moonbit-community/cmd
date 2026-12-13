///|
priv enum FindMetadata[T] {
  Unloaded
  Available(T)
  Unavailable(Error)
}

///|
async fn find_lookup_path(path : String) -> String {
  if !(@async.platform is Windows) && path.has_suffix("/") {
    if @fs.kind(path) != Directory {
      raise @os_error.OSError(@os_error.errno_ENOTDIR, context=path)
    }
    @fs.realpath(path)
  } else {
    path
  }
}

///|
#derive(Eq)
priv enum DirectoryKey {
  Identity(@xfs.FileIdentity)
  Canonical(String)
}

///|
async fn directory_key(path : String) -> DirectoryKey {
  match @xfs.identity(path) {
    Some(id) => Identity(id)
    None => Canonical(@fs.realpath(path))
  }
}

///|
fn is_link_loop(error : @os_error.OSError) -> Bool {
  let @os_error.OSError(code, ..) = error
  match @async.platform {
    Linux => code == 40
    MacOS => code == 62
    Windows => code == 1921
  }
}

///|
fn find_os_message(error : @os_error.OSError) -> String {
  if error.is_ENOENT() {
    "No such file or directory"
  } else if error.is_ENOTDIR() {
    "Not a directory"
  } else if error.is_EACCES() {
    "Permission denied"
  } else if is_link_loop(error) {
    "Too many levels of symbolic links"
  } else {
    let @os_error.OSError(code, ..) = error
    match (@async.platform, code) {
      (Linux, 39) | (MacOS, 66) | (Windows, 145) => "Directory not empty"
      (Linux | MacOS, 21) => "Is a directory"
      (Linux | MacOS, 28) | (Windows, 112) => "No space left on device"
      _ => error.to_string()
    }
  }
}

///|
fn metadata_message(error : Error, dimension : String) -> String {
  match error {
    @os_error.OSError(code, ..) if code == @os_error.errno_ENOTSUP =>
      "unsupported capability: " + dimension + " metadata"
    _ => find_error_message(error)
  }
}

///|
async fn Entry::metadata_error(
  self : Entry,
  error : Error,
  dimension : String,
) -> Unit {
  self.failed = true
  @stdio.stderr.write(
    "find: \{@quoting.locale_word(self.path)}: \{metadata_message(error, dimension)}\n",
  )
}

///|
async fn Entry::load_numbers(self : Entry) -> Unit {
  if self.numbers is Unloaded && self.kind is Some(kind) {
    self.numbers = Available(@filesystem.numbers(self.lookup, kind)) catch {
      error => Unavailable(error)
    }
  }
}

///|
async fn Entry::inode(self : Entry) -> UInt64? {
  if self.kind is Some(Regular | Directory) {
    self.load_numbers()
  }
  match self.numbers {
    Available({ inode: Some(inode), .. }) => return Some(inode)
    Unavailable(error) => self.metadata_error(error, "inode")
    _ =>
      self.metadata_error(
        @os_error.OSError(@os_error.errno_ENOTSUP, context=self.path),
        "inode",
      )
  }
  None
}

///|
async fn Entry::mount(self : Entry) -> @filesystem.Mount? {
  self.load_numbers()
  match self.numbers {
    Available(numbers) =>
      Some(self.filesystems.lookup(numbers.mount_id)) catch {
        error => {
          self.metadata_error(error, "filesystem")
          None
        }
      }
    Unavailable(error) => {
      self.metadata_error(error, "filesystem")
      None
    }
    Unloaded => None
  }
}

///|
async fn Entry::load_size(self : Entry) -> Unit {
  if self.size is Unloaded {
    self.size = try {
      let size = @fs.file_size(
        if self.follows_links && self.kind != Some(SymLink) {
          @fs.realpath(self.lookup)
        } else {
          self.lookup
        },
      )
      if size < 0L {
        raise @expression.ParseError(
          "negative entry size: \{@quoting.locale_word(self.path)}",
        )
      }
      Available(size)
    } catch {
      @os_error.OSError(_) as error => Unavailable(error)
      error => raise error
    }
  }
}

///|
async fn Entry::byte_size(self : Entry) -> Int64? {
  if self.kind is None {
    return None
  }
  self.load_size()
  match self.size {
    Available(value) => Some(value)
    Unavailable(error) => {
      self.metadata_error(error, "entry size")
      None
    }
    Unloaded => abort("size load did not finish")
  }
}

///|
async fn Entry::load_timestamp(
  self : Entry,
  kind : @fsops.TimestampKind,
) -> FindMetadata[@fsops.FileTimestamp] {
  let previous = match kind {
    AccessTime => self.atime
    ModificationTime => self.mtime
    StatusChangeTime => self.ctime
  }
  if !(previous is Unloaded) {
    return previous
  }
  let value = Available(
    @fsops.read_file_timestamp(
      self.lookup,
      kind,
      follow_symlink=self.follows_links && self.kind != Some(SymLink),
    ),
  ) catch {
    @os_error.OSError(_) as error => Unavailable(error)
    error => raise error
  }
  match kind {
    AccessTime => self.atime = value
    ModificationTime => self.mtime = value
    StatusChangeTime => self.ctime = value
  }
  value
}

///|
async fn Entry::timestamp(
  self : Entry,
  kind : @fsops.TimestampKind,
) -> @fsops.FileTimestamp? {
  if self.kind is None {
    return None
  }
  match self.load_timestamp(kind) {
    Available(value) => Some(value)
    Unavailable(error) => {
      self.metadata_error(error, "timestamp")
      None
    }
    Unloaded => abort("timestamp load did not finish")
  }
}

///|
// A directory listing can supply its children's types without a full stat.
// The first evaluated primary needing stat captures the requested fields. A root,
// a directory or a followed link has already been statted during traversal.
fn Expression::requires_stat(self : Expression, missing_kind~ : Bool) -> Bool {
  match self {
    Kind(_) | Inode(_, _) => missing_kind
    Empty
    | XKind(_)
    | SameFile(_)
    | Filesystem(_, ..)
    | Size(_, _, _)
    | TimeAge(_, _, ..)
    | Newer(_, _, ..)
    | Used(_) => true
    Action(Write(_, Formatted(parts))) =>
      parts.any(p => {
        match p {
          Field(Kind(target), ..) => target || missing_kind
          Field(Inode, ..) => missing_kind
          Field(
            Size
            | Device
            | Filesystem
            | LinkTarget
            | BirthTime(..)
            | Timestamp(_, _),
            ..
          ) => true
          _ => false
        }
      })
    _ => false
  }
}

///|
async fn Entry::ensure_stat(self : Entry, trace_stat : Bool) -> Bool {
  guard self.stat is Pending(needs, error_reported~) else { return true }
  let trace = if trace_stat {
    let path = access_path(self.path, self.depth, self.follows_links)
    trace_stat_call(path)
    Some(path)
  } else {
    None
  }
  self.kind = Some(
    stat_reference(
      self.follows_links,
      follow => @fs.kind(self.lookup, follow_symlink=follow),
      trace~,
    ),
  ) catch {
    @os_error.OSError(_) as err => {
      // Retry for later predicates, but diagnose a failed stat just once per visit.
      if !error_reported && !(self.ignore_race && err.is_ENOENT()) {
        self.stat = Pending(needs, error_reported=true)
        self.metadata_error(err, "file")
      }
      return false
    }
    err => raise err
  }
  self.stat = Loaded
  self.load_stat_fields(needs)
  true
}

///|
async fn Entry::load_stat_fields(self : Entry, needs : MetadataNeeds) -> Unit {
  if self.kind is None {
    return
  }
  if needs.identity {
    self.identity = Available(
      stat_reference(self.follows_links, follow => {
        path_identity(self.lookup, follow)
      }),
    ) catch {
      err => Unavailable(err)
    }
  }
  if needs.mount {
    self.load_numbers()
  }
  if needs.size || (needs.regular_size && self.kind == Some(Regular)) {
    self.load_size()
  }
  if needs.atime {
    ignore(self.load_timestamp(AccessTime))
  }
  if needs.mtime {
    ignore(self.load_timestamp(ModificationTime))
  }
  if needs.ctime {
    ignore(self.load_timestamp(StatusChangeTime))
  }
}

///|
async fn find_access(path : String, mode : Char) -> Bool {
  try {
    match mode {
      'r' => @fs.can_read(path)
      'w' => @fs.can_write(path)
      _ => @fs.can_execute(path)
    }
  } catch {
    @os_error.OSError(_) => false
    error => raise error
  }
}

///|
async fn Entry::followed_kind_matches(
  self : Entry,
  wanted : Set[Byte],
  trace_stat : Bool,
) -> Bool {
  guard self.kind is Some(kind) else { return false }
  let follow = !self.follows_links
  let trace = if trace_stat {
    Some(access_path(self.path, self.depth, self.follows_links))
  } else {
    None
  }
  let other = stat_reference(
    follow,
    dereference => @fs.kind(self.lookup, follow_symlink=dereference),
    trace~,
  ) catch {
    @os_error.OSError(_) as err if follow &&
      (err.is_ENOENT() || is_link_loop(err)) => kind
    @os_error.OSError(_) as err => {
      self.metadata_error(err, "target type")
      return false
    }
    err => raise err
  }
  wanted.contains(kind_code(other))
}

///|
// Reference operands and -xtype retry a missing or non-directory target
// with lstat. Traversal reports ENOTDIR on the entry itself.
async fn[T] stat_reference(
  follow : Bool,
  read : async (Bool) -> T,
  trace~ : String? = None,
) -> T {
  read(follow) catch {
    @os_error.OSError(_) as err if follow &&
      (err.is_ENOENT() || err.is_ENOTDIR()) => {
      if trace is Some(path) {
        trace_fallback(path)
      }
      read(false)
    }
    err => raise err
  }
}
