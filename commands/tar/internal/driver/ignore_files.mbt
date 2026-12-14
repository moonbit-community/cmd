///|
priv struct IgnoreFile {
  operand : Int32
  file : String
  inherited : Bool
}

///|
priv struct DirectoryIgnore {
  prefix : String
  inherited : Bool
  patterns : @ustar.IgnorePatterns
}

///|
fn ignored(active : Array[DirectoryIgnore], path : String) -> Bool {
  guard !active.is_empty() else { return false }
  let leaf = path.split("/").last().unwrap().to_owned()
  active.any(rule => rule.patterns.matches(path, leaf))
}

///|
/// The walker filters a directory's children immediately after visiting it.
/// Keep only rules from ancestors of the directory currently being visited.
async fn MemberOptions::read_ignores(
  self : MemberOptions,
  active : Array[DirectoryIgnore],
  operand : Int32,
  directory : String,
) -> Unit {
  active.retain(rule => rule.inherited && directory.has_prefix(rule.prefix))
  for source in self.ignores {
    if source.operand > operand {
      break
    }
    let name = source.file
    let path = if @path.Path(name).is_absolute() {
      name
    } else {
      directory + "/" + name
    }
    // Avoid blocking on a pipe in place of an ignore file.
    let kind = @fs.kind(path, follow_symlink=true) catch {
      @os_error.OsError(NotFound, ..) => continue
      error => raise list_io_error(name, "open", error, self.quoting)
    }
    match kind {
      Directory =>
        raise TarBytes(
          self.quoting.name(@utf8.encode(name), colon=true) +
          b": Is a directory\ntar: Error is not recoverable: exiting now",
        )
      Regular => ()
      _ => raise @archivefs.ArchiveError("not a regular file: " + name)
    }
    let file = @fs.open(path, mode=ReadOnly) catch {
      @os_error.OsError(NotFound, ..) => continue
      error => raise list_io_error(name, "open", error, self.quoting)
    }
    defer file.close()
    let patterns = @ustar.IgnorePatterns::new(name)
    let lines = @stream.LineScanner::from_binary(file)
    while lines.next() is Some(line) {
      patterns.add(line.data)
    }
    active.push({
      // The walker omits the leading "./" on source paths below ".".
      prefix: if directory == "." {
        ""
      } else {
        directory + "/"
      },
      inherited: source.inherited,
      patterns,
    })
  }
}
