///|
pub(all) struct Replacement {
  archive : String
  backup : String?
  newer_than : Int64?
  freshen : Bool
}

///|
async fn existing_kind(path : String) -> @fs.FileKind? {
  Some(@fs.kind(path, follow_symlink=false)) catch {
    @os_error.OsError(NotFound, ..) => None
    error => raise error
  }
}

///|
/// Stage on the destination filesystem. A failed write must leave the
/// original intact. As with extraction the caller controls the parent tree.
pub async fn replace_regular(
  path : String,
  bytes : BytesView,
  backup? : String,
) -> Unit {
  guard @fs.kind(path, follow_symlink=false) is Regular else {
    raise ArchiveError("not a regular file: " + path)
  }
  let parent = @path.Path(path).dirname().to_string()
  let stage = @tempio.Directory::new(
    prefix=".archive-",
    parent=Some(if parent == "" { "." } else { parent }),
  )
  defer stage.close()
  let temp = stage.path() + "/new"
  @fs.write_binary(temp, bytes, create_mode=CreateNew, permission=0o600)
  if backup is Some(suffix) {
    guard !suffix.is_empty() && !suffix.contains("/") && !suffix.contains("\\") else {
      raise ArchiveError("invalid backup suffix")
    }
    @fs.write_binary(
      path + suffix,
      read_archive(path),
      create_mode=CreateNew,
      permission=0o600,
    )
  }
  @fs.rename(temp, path, replace=true)
}

///|
pub async fn ExtractionTarget::matches(
  self : ExtractionTarget,
  root : String,
) -> Bool {
  let mut path = root
  for i, part in self.parts {
    path += "/" + part
    let kind = existing_kind(path)
    if i + 1 == self.parts.length() && self.entry.content is Regular(bytes) {
      guard kind is Some(Regular) else { return false }
      let file = open_regular(path)
      defer file.close()
      return read_bounded(file, MAX_BYTES)[:] == bytes
    }
    guard kind is Some(Directory) else { return false }
  }
  true
}
