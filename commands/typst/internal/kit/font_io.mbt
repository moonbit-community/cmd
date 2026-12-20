///|
async fn font_stat_kind(
  path : String,
  follow_symlink~ : Bool = true,
) -> @platform.FileKind {
  match @fs.kind(path, follow_symlink~) {
    Regular => File
    Directory => Dir
    SymLink => Symlink
    _ => Other
  }
}

///|
async fn font_read_dir_entries(path : String) -> Array[@platform.DirEntry] {
  let dir = @fs.opendir(path)
  defer dir.close()
  let entries : Array[@platform.DirEntry] = []
  while dir.next(include_hidden=true, include_special=false) is Some(entry) {
    // Non-directories still need lstat to distinguish files and symlinks.
    entries.push({
      name: entry.name,
      kind: if entry.is_dir {
        Some(Dir)
      } else {
        None
      },
    })
  }
  entries
}
