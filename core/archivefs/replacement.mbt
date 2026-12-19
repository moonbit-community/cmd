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
  if backup is Some(suffix) &&
    (suffix.is_empty() || suffix.contains("/") || suffix.contains("\\")) {
    raise ArchiveError("invalid backup suffix")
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
    let saved = stage.path() + "/old"
    copy_regular(path, saved)
    @fs.rename(saved, path + suffix, replace=false)
  }
  @fs.rename(temp, path, replace=true)
}

///|
async fn copy_regular(source : String, path : String) -> Unit {
  let original = open_regular(source)
  defer original.close()
  let output = @fs.open(
    path,
    mode=WriteOnly,
    create_mode=CreateNew,
    permission=0o600,
  )
  defer output.close()
  output.write_reader(original)
  output.sync(only_data=true)
}
