///|
async fn ensure_directory(path : String) -> Bool {
  @fs.mkdir(path) catch {
    @os_error.OsError(AlreadyExists, ..) => {
      guard @fs.kind(path, follow_symlink=false) is Directory else {
        raise ArchiveError("not a directory: " + path)
      }
      return false
    }
    error => raise error
  }
  true
}

///|
priv enum Target {
  File(String)
  Folder(Map[String, Target])
}

///|
pub struct ExtractionPlan {
  priv destinations : Map[String, Target]
  priv roots : Map[String, Map[String, Target]]
  priv skip_existing : Bool
  priv junk_paths : Bool
}

///|
pub struct ExtractionTarget {
  priv directories : ArrayView[String]
  priv file : (String, BytesView)?
  priv skip_existing : Bool
}

///|
pub fn ExtractionPlan::new(
  skip_existing~ : Bool = false,
  junk_paths~ : Bool = false,
) -> ExtractionPlan {
  { destinations: Map([]), roots: Map([]), skip_existing, junk_paths, }
}

///|
fn target_folder(
  parent : Map[String, Target],
  component : StringView,
  name : String,
) -> Map[String, Target] raise ArchiveError {
  let key = component.to_lower().to_owned()
  match parent.get(key) {
    Some(Folder(children)) => children
    Some(File(_)) => raise ArchiveError("conflicting member: " + name)
    None => {
      let children = Map([])
      parent[key] = Folder(children)
      children
    }
  }
}

///|
/// Register a member before writing any output. A caller that selects multiple
/// roots supplies their normalized, slash-separated destination prefixes.
pub fn ExtractionPlan::add(
  self : ExtractionPlan,
  entry : Member,
  directory~ : String = "",
) -> ExtractionTarget? raise ArchiveError {
  let parts = components(entry.name)
  let (directories, file) = match entry.content {
    HardLink(_) | Special =>
      raise ArchiveError("unsupported archive member type: " + entry.name)
    Directory if self.junk_paths => return None
    Directory => (parts[:], None)
    Regular(data) => {
      guard parts.last() is Some(leaf) else {
        raise ArchiveError("empty file name")
      }
      let end = if self.junk_paths { 0 } else { parts.length() - 1 }
      (parts[:end], Some((leaf, data)))
    }
  }
  let mut parent = self.destinations
  if self.roots.get(directory) is Some(root) {
    parent = root
  } else if !directory.is_empty() && directory != "." {
    for part in directory.split("/") {
      if part != "" && part != "." {
        parent = target_folder(parent, part, entry.name)
      }
    }
    self.roots[directory] = parent
  }
  for part in directories {
    parent = target_folder(parent, part, entry.name)
  }
  if file is Some((leaf, _)) {
    let key = leaf.to_lower()
    match parent.get(key) {
      None => parent[key] = File(leaf)
      Some(File(first)) if self.junk_paths &&
        self.skip_existing &&
        first == leaf => return None
      Some(_) => raise ArchiveError("conflicting member: " + entry.name)
    }
  }
  Some({ directories, file, skip_existing: self.skip_existing, })
}

///|
pub async fn ExtractionTarget::write(
  self : ExtractionTarget,
  root : String,
  replacement? : Replacement,
  on_create~ : async (String) -> Unit = _ => (),
) -> Unit {
  let { directories, file, skip_existing, } = self
  let mut path = root
  for i, component in directories {
    path = path + "/" + component
    if replacement is Some({ freshen: true, .. }) {
      guard existing_kind(path) is Some(Directory) else { return }
      continue
    }
    if ensure_directory(path) && file is None && i + 1 == directories.length() {
      on_create(path + "/")
    }
  }
  guard file is Some((leaf, data)) else { return }
  path = path + "/" + leaf
  if replacement is Some(policy) && !skip_existing {
    match existing_kind(path) {
      None if policy.freshen => return
      None => ()
      Some(Regular) => {
        if policy.newer_than is Some(seconds) &&
          @fs.mtime(path).sec() >= seconds {
          return
        }
        if policy.archive != "-" && same_file(path, policy.archive) {
          raise ArchiveError("destination is the input archive: " + path)
        }
        replace_regular(path, data, backup?=policy.backup)
        on_create(path)
        return
      }
      Some(_) => raise ArchiveError("not a regular file: " + path)
    }
  }
  if create_new(path, file => file.write(data)) {
    on_create(path)
  } else if !skip_existing {
    raise ArchiveError("destination already exists: " + path)
  }
}

///|
async fn same_file(path : String, archive : String) -> Bool {
  match (@xfs.identity(path), @xfs.identity(archive)) {
    (Some(left), Some(right)) => left == right
    _ => @fs.realpath(path) == @fs.realpath(archive)
  }
}

///|
pub async fn ExtractionTarget::matches(
  self : ExtractionTarget,
  root : String,
) -> Bool {
  let mut path = root
  for part in self.directories {
    path += "/" + part
    guard existing_kind(path) is Some(Directory) else { return false }
  }
  guard self.file is Some((leaf, bytes)) else { return true }
  path += "/" + leaf
  guard existing_kind(path) is Some(Regular) else { return false }
  let file = open_regular(path)
  defer file.close()
  let size = file.size()
  guard size <= MAX_BYTES.to_int64() else {
    raise ArchiveError("archive size limit exceeded")
  }
  guard size == bytes.length().to_int64() else { return false }
  let mut remaining = bytes
  while file.read() is Some(chunk) {
    guard remaining.has_prefix(chunk) else { return false }
    remaining = remaining[chunk.length():]
  }
  remaining.is_empty()
}

///|
/// Extract regular files and directories in a caller-controlled tree. Directory
/// checks and subsequent opens use separate path operations. The caller must
/// prevent other processes from replacing paths during extraction. An I/O
/// error can leave files already created in the destination.
pub async fn extract(
  members : ArrayView[Member],
  root : String,
  skip_existing~ : Bool = false,
  create_root~ : Bool = true,
  junk_paths~ : Bool = false,
  replacement? : (Int32) -> Replacement,
  on_create~ : async (Int32, String) -> Unit = (_, _) => (),
) -> Unit {
  let plan = ExtractionPlan::new(skip_existing~, junk_paths~)
  let targets = []
  for index, entry in members {
    if plan.add(entry) is Some(target) {
      targets.push((index, target))
    }
  }
  if create_root {
    ignore(ensure_directory(root))
  } else {
    guard @fs.kind(root, follow_symlink=false) is Directory else {
      raise ArchiveError("not a directory: " + root)
    }
  }
  for (index, target) in targets {
    target.write(root, replacement?=replacement.map(policy => policy(index)), on_create=path => {
      on_create(index, path)
    })
  }
}
