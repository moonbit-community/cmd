///|
priv enum SizeNeed {
  NoSize
  RegularOnly
  AllEntries
}

///|
priv struct MetadataNeeds {
  mut identity : Bool
  mut inode : Bool
  mut mount : Bool
  mut size : SizeNeed
  mut atime : Bool
  mut mtime : Bool
  mut ctime : Bool
}

///|
fn MetadataNeeds::new() -> MetadataNeeds {
  {
    identity: false,
    inode: false,
    mount: false,
    size: NoSize,
    atime: false,
    mtime: false,
    ctime: false,
  }
}

///|
fn MetadataNeeds::timestamp(
  self : MetadataNeeds,
  kind : @fsops.TimestampKind,
) -> Unit {
  match kind {
    AccessTime => self.atime = true
    ModificationTime => self.mtime = true
    StatusChangeTime => self.ctime = true
  }
}

///|
fn MetadataNeeds::collect(
  self : MetadataNeeds,
  expression : Expression,
) -> Unit {
  match expression {
    SameFile(_) => self.identity = true
    Inode(_, _) => self.inode = true
    Filesystem(_, ..) => self.mount = true
    Empty => if self.size is NoSize { self.size = RegularOnly }
    Size(_, _, _) => self.size = AllEntries
    Action(Write(_, Formatted(parts))) =>
      for part in parts {
        match part {
          Field(Size, ..) => self.size = AllEntries
          Field(Inode, ..) => self.inode = true
          Field(Filesystem | Device, ..) => self.mount = true
          Field(Timestamp(kind, _), ..) => self.timestamp(kind)
          _ => ()
        }
      }
    TimeAge(kind, _, ..) | Newer(kind, _, ..) => self.timestamp(kind)
    Used(_) => {
      self.atime = true
      self.ctime = true
    }
    Not(inner) | Observed(inner, _) => self.collect(inner)
    And(left, right) | Or(left, right) | Comma(left, right) => {
      self.collect(left)
      self.collect(right)
    }
    _ => ()
  }
}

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
      // ENOTDIR on both supported POSIX hosts.
      raise @os_error.OsError::from_errno(20, context=path)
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
fn is_link_loop(error : @os_error.OsError) -> Bool {
  let @os_error.OsError(_, raw_code=code, ..) = error
  match @async.platform {
    MacOS => code == 62
    Windows => code == 1921
    _ => code == 40
  }
}

///|
fn find_os_message(error : @os_error.OsError) -> String {
  let @os_error.OsError(kind, raw_code=code, ..) = error
  match kind {
    NotFound => "No such file or directory"
    NotDirectory => "Not a directory"
    AccessDenied => "Permission denied"
    NotEmpty => "Directory not empty"
    _ if is_link_loop(error) => "Too many levels of symbolic links"
    _ =>
      match (@async.platform, code) {
        (Linux | MacOS, 21) => "Is a directory"
        (Linux | MacOS, 28) | (Windows, 112) => "No space left on device"
        _ => error.to_string()
      }
  }
}

///|
fn metadata_message(error : Error, dimension : String) -> String {
  match error {
    @mountinfo.NumbersUnavailable
    | IdentityUnavailable
    | @os_error.OsError(OperationNotSupported, ..) =>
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
  @stdio.stderr.text.write(
    "find: \{@quoting.locale_word(self.path)}: \{metadata_message(error, dimension)}\n",
  )
}

///|
async fn Entry::missing_link_text(self : Entry) -> Unit {
  self.failed = true
  @stdio.stderr.text.write(
    "find: \{@quoting.locale_word(self.path)}: stored symbolic-link target unavailable\n",
  )
}

///|
async fn Entry::load_numbers(self : Entry) -> Unit {
  if self.numbers is Unloaded && self.kind is Some(kind) {
    self.numbers = Available(@mountinfo.file_numbers(self.lookup, kind)) catch {
      error => Unavailable(error)
    }
  }
}

///|
async fn Entry::inode(self : Entry) -> UInt64 {
  if self.kind is Some(Regular | Directory) {
    self.load_numbers()
  }
  match self.numbers {
    Available({ inode: Some(inode), .. }) => return inode
    Unavailable(error) => self.metadata_error(error, "inode")
    _ => self.metadata_error(IdentityUnavailable, "inode")
  }
  raise SkipEntry
}

///|
async fn Entry::mount(self : Entry) -> @mountinfo.Mount? {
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
      @os_error.OsError(_, ..) as error => Unavailable(error)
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
    @os_error.OsError(_, ..) as error => Unavailable(error)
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
    @os_error.OsError(_, ..) as err => {
      // Retry for later predicates, but diagnose a failed stat just once per visit.
      if !error_reported &&
        !(self.ignore_race && err is @os_error.OsError(NotFound, ..)) {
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
  if needs.size is AllEntries ||
    (needs.size is RegularOnly && self.kind == Some(Regular)) {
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
    @os_error.OsError(_, ..) => false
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
    @os_error.OsError(_, ..) as err if follow &&
      (err is @os_error.OsError(NotFound, ..) || is_link_loop(err)) => kind
    @os_error.OsError(_, ..) as err => {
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
    @os_error.OsError(NotFound | NotDirectory, ..) if follow => {
      if trace is Some(path) {
        trace_fallback(path)
      }
      read(false)
    }
    err => raise err
  }
}
