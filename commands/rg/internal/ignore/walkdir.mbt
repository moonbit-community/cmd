// A port of the parts of the `walkdir` crate (v2) used by the sequential
// `Walk` iterator: a depth-first recursive directory iterator with optional
// sorting, symlink following (with loop detection) and depth limits.

///|
/// A raw directory entry. This models both `walkdir::DirEntry` and ignore's
/// `DirEntryRaw` (they are essentially the same thing).
priv struct RawEntry {
  /// The path as reported by `read_dir` (even if it's a symbolic link).
  path : String
  /// The file type. When `follow_link` is set, this is the file type of the
  /// link target.
  ty : @sys.FileType
  /// Is set when this entry was created from a symbolic link and the user
  /// expects the iterator to follow symbolic links.
  follow_link : Bool
  /// The depth at which this entry was generated relative to the root.
  depth : Int32
  /// Whether this entry was produced by the walkdir iterator (affects the
  /// rendering of metadata errors only).
  from_walkdir : Bool
}

///|
fn RawEntry::path_is_symlink(self : RawEntry) -> Bool {
  self.ty is Symlink || self.follow_link
}

///|
fn RawEntry::file_name(self : RawEntry) -> String {
  path_file_name(self.path).unwrap_or(self.path)
}

///|
fn RawEntry::is_dir(self : RawEntry) -> Bool {
  self.ty is Dir
}

///|
async fn RawEntry::metadata(self : RawEntry) -> @sys.Metadata {
  let md = try {
    if self.follow_link {
      @sys.metadata(self.path)
    } else {
      @sys.symlink_metadata(self.path)
    }
  } catch {
    err =>
      if self.from_walkdir {
        let werr = WdError::from_path(self.depth, self.path, err)
        raise IgnoreError::Io(werr.to_io_error())
          .with_depth(self.depth)
          .with_path(self.path)
      } else {
        raise IgnoreError::Io(@sys.from_error(err))
          .with_depth(self.depth)
          .with_path(self.path)
      }
  }
  md
}

///|
/// Builds an entry from a path. When `follow` is true, `metadata` is used
/// (following symlinks), otherwise `symlink_metadata`.
async fn RawEntry::from_path(
  depth : Int32,
  path : String,
  follow : Bool,
  follow_link~ : Bool,
  from_walkdir~ : Bool,
) -> RawEntry {
  let md = if follow {
    @sys.metadata(path)
  } else {
    @sys.symlink_metadata(path)
  }
  { path, ty: md.file_type, follow_link, depth, from_walkdir, }
}

///|
/// Canonical path evidence used only for followed-directory loop detection.
async fn canonical_for_loop(path : String) -> String? {
  // Preserve metadata errors before the optional canonical-path observation.
  ignore(@sys.metadata(path))
  Some(canonicalize(path)) catch {
    _ => None
  }
}

///|
priv enum WdErrorInner {
  Io(path~ : String?, err~ : @sys.IoError)
  Loop(ancestor~ : String, child~ : String)
}

///|
/// An error produced by the walkdir iterator (`walkdir::Error`).
priv struct WdError {
  depth : Int32
  inner : WdErrorInner
}

///|
fn WdError::from_path(depth : Int32, path : String, err : Error) -> WdError {
  { depth, inner: Io(path=Some(path), err=@sys.from_error(err)), }
}

///|
fn WdError::from_io(depth : Int32, err : Error) -> WdError {
  { depth, inner: Io(path=None, err=@sys.from_error(err)), }
}

///|
fn WdError::path(self : WdError) -> String? {
  match self.inner {
    Io(path~, ..) => path
    Loop(child~, ..) => Some(child)
  }
}

///|
fn WdError::loop_ancestor(self : WdError) -> String? {
  match self.inner {
    Loop(ancestor~, ..) => Some(ancestor)
    _ => None
  }
}

///|
/// Renders like `walkdir::Error`'s `Display`.
fn WdError::to_string(self : WdError) -> String {
  match self.inner {
    Io(path=None, err~) => Show::to_string(err)
    Io(path=Some(path), err~) =>
      "IO error for operation on \{path}: \{Show::to_string(err)}"
    Loop(ancestor~, child~) =>
      "File system loop found: \{child} points to an ancestor \{ancestor}"
  }
}

///|
/// Converts to an I/O error like `impl From<walkdir::Error> for io::Error`.
fn WdError::to_io_error(self : WdError) -> @sys.IoError {
  let kind = match self.inner {
    Io(err~, ..) => @sys.from_error(err).kind()
    Loop(..) => Other
  }
  @sys.IoError::other(kind, self.to_string())
}

///|
/// Build an error from a walkdir error (`Error::from_walkdir`).
fn IgnoreError::from_walkdir(err : WdError) -> IgnoreError {
  let depth = err.depth
  if (err.loop_ancestor(), err.path()) is (Some(anc), Some(child)) {
    return WithDepth(depth~, err=Loop(ancestor=anc, child~))
  }
  let path = err.path()
  let mut ig_err = IgnoreError::WithDepth(depth~, err=Io(err.to_io_error()))
  if path is Some(path) {
    ig_err = WithPath(path~, err=ig_err)
  }
  ig_err
}

///|
priv struct WalkDirOptions {
  follow_links : Bool
  max_depth : Int32
  sorter : ((RawEntry, RawEntry) -> Int32)?
}

///|
priv struct Directory {
  entries : Iter[Result[RawEntry, WdError]]
  ancestor : Ancestor?
}

///|
priv struct Ancestor {
  path : String
  canonical : String?
}

///|
/// The walkdir recursive iterator (`walkdir::IntoIter`).
priv struct WalkDirIter {
  opts : WalkDirOptions
  mut start : String?
  stack : Array[Directory]
}

///|
fn WalkDirIter::new(root : String, opts : WalkDirOptions) -> WalkDirIter {
  { opts, start: Some(root), stack: [], }
}

///|
async fn WalkDirIter::next(self : WalkDirIter) -> Result[RawEntry, WdError]? {
  if self.start is Some(start) {
    self.start = None
    let dent = RawEntry::from_path(
      0,
      start,
      false,
      follow_link=false,
      from_walkdir=true,
    ) catch {
      e => return Some(Err(WdError::from_path(0, start, e)))
    }
    return Some(self.handle_entry(dent))
  }
  while self.stack.last() is Some(dir) {
    match dir.entries.next() {
      None => ignore(self.stack.pop())
      Some(Err(err)) => return Some(Err(err))
      Some(Ok(dent)) => return Some(self.handle_entry(dent))
    }
  }
  None
}

///|
/// Skips the current directory.
///
/// This causes the iterator to stop traversing the contents of the least
/// recently yielded directory.
fn WalkDirIter::skip_current_dir(self : WalkDirIter) -> Unit {
  ignore(self.stack.pop())
}

///|
async fn WalkDirIter::handle_entry(
  self : WalkDirIter,
  dent : RawEntry,
) -> Result[RawEntry, WdError] {
  let mut dent = dent
  if self.opts.follow_links && dent.ty is Symlink {
    match self.follow(dent) {
      Ok(d) => dent = d
      Err(e) => return Err(e)
    }
  }
  let is_normal_dir = !(dent.ty is Symlink) && dent.is_dir()
  if is_normal_dir {
    if self.push(dent) is Err(e) {
      return Err(e)
    }
  } else if dent.depth == 0 && dent.ty is Symlink {
    // A root symlink is traversed without changing its reported type.
    let md = @sys.metadata(dent.path) catch {
      e => return Err(WdError::from_path(dent.depth, dent.path, e))
    }
    if md.file_type is Dir {
      if self.push(dent) is Err(e) {
        return Err(e)
      }
    }
  }
  Ok(dent)
}

///|
async fn WalkDirIter::push(
  self : WalkDirIter,
  dent : RawEntry,
) -> Result[Unit, WdError] {
  let depth = dent.depth
  // A yielded directory can still be skipped by the caller at the depth limit.
  // Keep its frame without opening or statting its children.
  if depth >= self.opts.max_depth {
    self.stack.push({ entries: [].iter(), ancestor: None, })
    return Ok(())
  }
  let entries : Array[Result[RawEntry, WdError]] = []
  let children = @sys.read_dir(dent.path) catch {
    err => {
      entries.push(Err(WdError::from_path(depth, dent.path, err)))
      []
    }
  }
  for child in children {
    let path = path_join(dent.path, child.name)
    let ty = child.file_type(path) catch {
      err => {
        entries.push(Err(WdError::from_path(depth + 1, path, err)))
        continue
      }
    }
    entries.push(
      Ok({ path, ty, follow_link: false, depth: depth + 1, from_walkdir: true, }),
    )
  }
  if self.opts.sorter is Some(cmp) {
    entries
    .mut_view()
    .stable_sort_by((a, b) => {
      match (a, b) {
        (Ok(a), Ok(b)) => cmp(a, b)
        (Err(_), Err(_)) => 0
        (Ok(_), Err(_)) => 1
        (Err(_), Ok(_)) => -1
      }
    })
  }
  let ancestor = if self.opts.follow_links {
    let canonical = canonical_for_loop(dent.path) catch {
      err => return Err(WdError::from_io(depth, err))
    }
    Some({ path: dent.path, canonical, })
  } else {
    None
  }
  self.stack.push({ entries: entries.iter(), ancestor, })
  Ok(())
}

///|
async fn WalkDirIter::follow(
  self : WalkDirIter,
  dent : RawEntry,
) -> Result[RawEntry, WdError] {
  let dent = RawEntry::from_path(
    dent.depth,
    dent.path,
    true,
    follow_link=true,
    from_walkdir=true,
  ) catch {
    e => return Err(WdError::from_path(dent.depth, dent.path, e))
  }
  // The only way a symlink can cause a loop is if it points
  // to a directory. Otherwise, it always points to a leaf
  // and we can omit any loop checks.
  if dent.is_dir() {
    if self.check_loop(dent.path) is Err(e) {
      return Err(e)
    }
  }
  Ok(dent)
}

///|
async fn WalkDirIter::check_loop(
  self : WalkDirIter,
  child : String,
) -> Result[Unit, WdError] {
  let canonical = canonical_for_loop(child) catch {
    err => return Err(WdError::from_io(self.stack.length(), err))
  }
  for i in self.stack.length()>..0 {
    guard self.stack[i].ancestor is Some(ancestor) else { continue }
    if (ancestor.canonical, canonical) is (Some(a), Some(b)) && a == b {
      return Err({
        depth: self.stack.length(),
        inner: Loop(ancestor=ancestor.path, child~),
      })
    }
  }
  Ok(())
}
