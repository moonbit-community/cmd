///|
pub(all) suberror ArchiveError {
  ArchiveError(String)
}

///|
pub const MAX_BYTES : Int32 = 64 * 1024 * 1024

///|
pub const MAX_ENTRIES : Int32 = 65535

///|
pub(all) enum Content {
  Regular(BytesView)
  Directory
  HardLink(String)
  Special
}

///|
pub(all) struct Member {
  name : String
  content : Content
}

///|
pub async fn read_bounded(reader : &@io.BinaryReader, limit : Int32) -> Bytes {
  let output = @buffer.Buffer()
  while reader.read() is Some(chunk) {
    guard chunk.length() <= limit - output.length() else {
      raise ArchiveError("archive size limit exceeded")
    }
    output.write_bytesview(chunk)
  }
  output.to_bytes()
}

///|
pub async fn read_archive(path : String) -> Bytes {
  if path == "-" {
    return read_bounded(@stdio.stdin, MAX_BYTES)
  }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  read_bounded(file, MAX_BYTES)
}

///|
pub async fn write_archive(path : String, bytes : BytesView) -> Unit {
  if path == "-" {
    @stdio.stdout.write(bytes)
  } else {
    @fs.write_binary(path, bytes, create_mode=CreateNew) catch {
      @os_error.OsError(AlreadyExists, ..) =>
        raise ArchiveError("archive already exists: " + path)
      error => raise error
    }
  }
}

///|
fn components(
  name : String,
  host_names~ : Bool = false,
) -> Array[String] raise ArchiveError {
  guard !name.is_empty() && !name.has_prefix("/") && !name.contains("\u0000") else {
    raise ArchiveError("invalid archive member: " + name)
  }
  let parts = []
  for part in name.split("/") {
    if part == "" || part == "." {
      continue
    }
    guard part != ".." else {
      raise ArchiveError("invalid archive member: " + name)
    }
    if host_names && !@platform.is_windows() {
      parts.push(part.to_owned())
      continue
    }
    let stem = part.split(".").next().unwrap().trim_end().to_lower()
    let device = match stem {
      "aux" | "con" | "prn" | "nul" | "conin$" | "conout$" => true
      ['c', 'o', 'm', '0'..<='9' | '¹' | '²' | '³']
      | ['l', 'p', 't', '0'..<='9' | '¹' | '²' | '³'] => true
      _ => false
    }
    guard !device &&
      !part.contains("\\") &&
      !part.has_suffix(".") &&
      !part.has_suffix(" ") else {
      raise ArchiveError("invalid archive member: " + name)
    }
    for ch in part {
      guard ch >= ' ' && ch != '\u007f' && !":<>\"|?*".contains(ch.to_string()) else {
        raise ArchiveError("invalid archive member: " + name)
      }
    }
    parts.push(part.to_owned())
  }
  parts
}

///|
async fn input_kind(
  path : String,
  operand : String,
  missing : (async (String, @os_error.Kind) -> Unit)?,
) -> @fs.FileKind? {
  Some(@fs.kind(path, follow_symlink=false)) catch {
    @os_error.OsError(kind, ..) as error if kind == NotFound ||
      kind == NotDirectory => {
      guard missing is Some(report) else { raise error }
      report(operand, kind)
      None
    }
    error => raise error
  }
}

///|
async fn input_root(
  path : String,
  missing : (async (String, @os_error.Kind) -> Unit)?,
  host_names~ : Bool,
  base~ : String,
) -> String? {
  if path.is_empty() && missing is Some(report) {
    report(path, NotFound)
    return None
  }
  let (parts, literal_leaf) = if path.has_suffix(" ") &&
    missing is Some(_) &&
    !host_names {
    match path.rev_find("/") {
      Some(0) => raise ArchiveError("invalid archive member: " + path)
      Some(i) =>
        (components(path[:i].to_owned()), Some(path[i + 1:].to_owned()))
      None => ([], Some(path))
    }
  } else {
    let parts = components(path, host_names~) catch {
      ArchiveError(_) as error => {
        // Windows cannot address these literal POSIX component names. Keep
        // them out of Win32 path resolution, including device and drive names.
        guard host_names &&
          @platform.is_windows() &&
          !path.has_prefix("/") &&
          !path.split("/").any(part => part == "..") &&
          missing is Some(report) else {
          raise error
        }
        report(path, NotFound)
        return None
      }
    }
    (parts, None)
  }
  let mut name = base
  for i, part in parts {
    name = if name == "" || name.has_suffix("/") {
      name + part
    } else {
      name + "/" + part
    }
    if i + 1 < parts.length() || literal_leaf is Some(_) {
      guard input_kind(name, path, missing) is Some(kind) else { return None }
      if !(kind is Directory) {
        if kind is Regular && missing is Some(report) {
          report(path, NotDirectory)
          return None
        }
        raise ArchiveError("not a directory: " + name)
      }
    }
  }
  let root = if name == "" { "." } else { name }
  if literal_leaf is Some(leaf) && missing is Some(report) {
    // On Windows, normal path lookup trims terminal spaces. Directory entries
    // retain the literal name, so a missing operand can be diagnosed exactly.
    let children = @fs.readdir(root, include_hidden=true)
    if children.contains(leaf) {
      raise ArchiveError("invalid archive member: " + path)
    }
    report(path, NotFound)
    return None
  }
  Some(root)
}

///|
pub(all) struct WalkOptions {
  recursive : Bool
  exclude : ((String) -> Bool)?
}

///|
pub(all) enum DirectoryEntries {
  AllChildren
  OnlyChild(String)
  DirectoryOnly
  OmitDirectory
}

///|
/// Children follow directory enumeration order unless sorting is requested.
pub async fn walk(
  paths : ArrayView[String],
  recursive~ : Bool,
  sort_children~ : Bool = true,
  for_operand? : (Int32) -> WalkOptions,
  missing? : async (String) -> Unit,
  visit : async (String, @fs.FileKind) -> Unit,
) -> Unit {
  let on_missing : (async (String, @os_error.Kind) -> Unit)? = match missing {
    Some(report) => Some((path, _) => report(path))
    None => None
  }
  walk_inputs(
    paths,
    recursive~,
    order_children=children => if sort_children { children.sort() },
    for_operand?,
    preserve_names=false,
    missing=on_missing,
    (source, _, kind) => visit(source, kind),
  )
}

///|
async fn walk_inputs(
  paths : ArrayView[String],
  dereference~ : Bool = false,
  recursive~ : Bool,
  order_children~ : (Array[String]) -> Unit raise,
  for_operand? : (Int32) -> WalkOptions,
  on_operand? : (Int32) -> Unit,
  inspect_directory? : async (Int32, String, String, Int32) -> DirectoryEntries,
  directory_for_operand? : (Int32) -> String,
  preserve_names~ : Bool,
  missing~ : (async (String, @os_error.Kind) -> Unit)?,
  visit : async (String, String, @fs.FileKind) -> Unit,
) -> Unit {
  let seen : Set[String] = Set([])
  let mut count = 0
  let pending = []
  for index, path in paths {
    if on_operand is Some(notify) {
      notify(index)
    }
    let options = match for_operand {
      Some(select) => select(index)
      None => { recursive, exclude: None, }
    }
    if options.exclude is Some(exclude) && exclude(path) {
      continue
    }
    let base = if directory_for_operand is Some(directory) {
      directory(index)
    } else {
      ""
    }
    guard input_root(path, missing, host_names=preserve_names, base~)
      is Some(root) else {
      continue
    }
    let require_directory = path.has_suffix("/") || path.has_suffix("/.")
    pending.push((root, if preserve_names { path } else { root }))
    while pending.pop() is Some((source, name)) {
      let operand = if source == root { path } else { name }
      guard input_kind(source, operand, missing) is Some(kind) else { continue }
      let kind = if dereference && kind is SymLink {
        let target = @fs.kind(source)
        guard target is Regular else {
          raise ArchiveError("cannot follow non-file link: " + source)
        }
        target
      } else {
        kind
      }
      if source == root && require_directory && !(kind is Directory) {
        if kind is Regular && missing is Some(report) {
          report(path, NotDirectory)
          continue
        }
        raise ArchiveError("not a directory: " + source)
      }
      if !preserve_names {
        if seen.contains(source) {
          continue
        }
        seen.insert(source)
      }
      let children = if kind is Directory && inspect_directory is Some(inspect) {
        inspect(index, source, name, count)
      } else {
        AllChildren
      }
      if children is OmitDirectory {
        continue
      }
      guard count < MAX_ENTRIES else {
        raise ArchiveError("too many archive members")
      }
      count += 1
      match kind {
        Regular => visit(source, name, kind)
        Directory => {
          visit(source, name, kind)
          if options.recursive && !(children is DirectoryOnly) {
            let names = match children {
              OnlyChild(path) => [path]
              _ => {
                let names = @fs.readdir(source, include_hidden=true)
                order_children(names)
                names
              }
            }
            for i = names.length() - 1; i >= 0; i = i - 1 {
              let child = names[i]
              let path = if name == "." && !preserve_names {
                child
              } else if name.has_suffix("/") {
                name + child
              } else {
                name + "/" + child
              }
              if children is AllChildren &&
                options.exclude is Some(exclude) &&
                exclude(path) {
                continue
              }
              guard !components(child, host_names=preserve_names).is_empty() else {
                raise ArchiveError("invalid archive member: " + child)
              }
              pending.push(
                (if source == "." { child } else { source + "/" + child }, path),
              )
            }
          }
        }
        _ => raise ArchiveError("unsupported archive member type: " + name)
      }
    }
  }
}

///|
pub async fn open_regular(name : String) -> @fs.File {
  let file = @fs.open(name, mode=ReadOnly)
  errdefer file.close()
  guard file.kind() is Regular else {
    raise ArchiveError("not a regular file: " + name)
  }
  file
}

///|
pub async fn collect(
  paths : ArrayView[String],
  recursive~ : Bool,
  check_source? : (String) -> Unit raise,
  include_file? : async (String, String) -> Bool,
  on_mtime? : (Int64) -> Unit,
  for_operand? : (Int32) -> WalkOptions,
  directory_for_operand? : (Int32) -> String,
  on_operand? : (Int32, Int32) -> Unit,
  inspect_directory? : async (Int32, String, String, Int32) -> DirectoryEntries,
  preserve_names~ : Bool = false,
  hard_dereference~ : Bool = false,
  dereference~ : Bool = false,
  order_children~ : (Array[String]) -> Unit raise = children => children.sort(),
  missing? : async (Int32, String, @os_error.Kind) -> Unit,
) -> Array[Member] {
  let members = []
  let mut remaining = MAX_BYTES
  let first_names : Map[String, String]? = if preserve_names &&
    !hard_dereference {
    Some(Map([]))
  } else {
    None
  }
  let report : (async (String, @os_error.Kind) -> Unit)? = match missing {
    Some(on_missing) =>
      Some((path, kind) => on_missing(members.length(), path, kind))
    None => None
  }
  walk_inputs(
    paths,
    dereference~,
    recursive~,
    order_children~,
    for_operand?,
    directory_for_operand?,
    on_operand?=on_operand.map(notify => i => notify(i, members.length())),
    inspect_directory?,
    preserve_names~,
    missing=report,
    (source, name, kind) => {
      if kind is Directory {
        if on_mtime is Some(emit) {
          emit(@fs.mtime(source, follow_symlink=false).sec())
        }
        members.push({
          name: if name.has_suffix("/") {
            name
          } else {
            name + "/"
          },
          content: Directory,
        })
      } else {
        if include_file is Some(accept) && !accept(source, name) {
          return
        }
        if first_names is Some(names) && names.get(source) is Some(first) {
          if on_mtime is Some(emit) {
            emit(@fs.mtime(source, follow_symlink=false).sec())
          }
          members.push({ name, content: HardLink(first), })
          return
        }
        if check_source is Some(check) {
          check(source)
        }
        let file = open_regular(source)
        defer file.close()
        if on_mtime is Some(emit) {
          emit(file.mtime().sec())
        }
        let data = read_bounded(file, remaining)
        remaining -= data.length()
        if first_names is Some(names) {
          names[source] = name
        }
        members.push({ name, content: Regular(data[:]), })
      }
    },
  )
  members
}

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
  File
  Folder(Map[String, Target])
}

///|
pub struct ExtractionPlan {
  priv destinations : Map[String, Target]
  priv roots : Map[String, Map[String, Target]]
  priv kept_names : Set[String]
  priv skip_existing : Bool
  priv junk_paths : Bool
}

///|
pub struct ExtractionTarget {
  priv entry : Member
  priv parts : ArrayView[String]
  priv skip_existing : Bool
}

///|
pub fn ExtractionPlan::new(
  skip_existing~ : Bool = false,
  junk_paths~ : Bool = false,
) -> ExtractionPlan {
  {
    destinations: Map([]),
    roots: Map([]),
    kept_names: Set([]),
    skip_existing,
    junk_paths,
  }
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
    Some(File) => raise ArchiveError("conflicting member: " + name)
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
  let full = components(entry.name)
  match entry.content {
    HardLink(_) | Special =>
      raise ArchiveError("unsupported archive member type: " + entry.name)
    Regular(_) if full.is_empty() => raise ArchiveError("empty file name")
    _ => ()
  }
  let parts = if self.junk_paths {
    if entry.content is Directory {
      return None
    }
    let name = full.last().unwrap()
    if self.skip_existing {
      let key = if directory.is_empty() { name } else { directory + "/" + name }
      if self.kept_names.contains(key) {
        return None
      }
      self.kept_names.insert(key)
    }
    full[full.length() - 1:]
  } else {
    full[:]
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
  for i, part in parts {
    if i + 1 == parts.length() && entry.content is Regular(_) {
      let key = part.to_lower()
      guard !parent.contains(key) else {
        raise ArchiveError("conflicting member: " + entry.name)
      }
      parent[key] = File
    } else {
      parent = target_folder(parent, part, entry.name)
    }
  }
  Some({ entry, parts, skip_existing: self.skip_existing, })
}

///|
pub async fn ExtractionTarget::write(
  self : ExtractionTarget,
  root : String,
  replacement? : Replacement,
  on_create~ : async (String) -> Unit = _ => (),
) -> Unit {
  let { entry, parts, skip_existing, } = self
  let mut path = root
  for
    i, component in parts[:if entry.content is Directory {
      parts.length()
    } else {
      parts.length() - 1
    }] {
    path = path + "/" + component
    if replacement is Some({ freshen: true, .. }) {
      guard existing_kind(path) is Some(Directory) else { return }
      continue
    }
    if ensure_directory(path) &&
      entry.content is Directory &&
      i + 1 == parts.length() {
      on_create(path + "/")
    }
  }
  if entry.content is Regular(data) {
    path = path + "/" + parts.last().unwrap()
    if replacement is Some(policy) && !skip_existing {
      match existing_kind(path) {
        None if policy.freshen => return
        None => ()
        Some(Regular) => {
          if policy.newer_than is Some(seconds) &&
            @fs.mtime(path).sec() >= seconds {
            return
          }
          if policy.archive != "-" &&
            @fs.realpath(path) == @fs.realpath(policy.archive) {
            raise ArchiveError("destination is the input archive: " + path)
          }
          replace_regular(path, data, backup?=policy.backup)
          on_create(path)
          return
        }
        Some(_) => raise ArchiveError("not a regular file: " + path)
      }
    }
    let file = @fs.open(path, mode=WriteOnly, create_mode=CreateNew) catch {
      @os_error.OsError(AlreadyExists, ..) if skip_existing => return
      @os_error.OsError(AlreadyExists, ..) =>
        raise ArchiveError("destination already exists: " + path)
      error => raise error
    }
    defer file.close()
    file.write(data)
    on_create(path)
  }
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
