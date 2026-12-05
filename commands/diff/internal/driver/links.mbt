///|
async fn file_type_name(input : InputPath, kind : @fs.FileKind) -> String {
  if input.path == "-" {
    let descriptor = @terminal.descriptor_kind(0) catch {
      _ =>
        raise DiffError(
          "unsupported capability: standard input descriptor kind",
        )
    }
    return match descriptor {
      Regular =>
        if @terminal.regular_stdin_size() == Some(0L) {
          "a regular empty file"
        } else {
          "a regular file"
        }
      Pipe => "a fifo"
      Socket => "a socket"
      CharDevice | Console => "a character special file"
      BlockDevice => "a block special file"
      Directory => "a directory"
      SymLink => "a symbolic link"
      _ => "an unknown file type"
    }
  }
  if kind is Regular && @fs.file_size(input.path) == 0L {
    "a regular empty file"
  } else {
    kind_name(kind)
  }
}

///|
async fn compare_links(task : Comparison, settings : DiffSettings) -> Int32 {
  let (left_dir, left_name) = path_parts(task.left.path)
  let (right_dir, right_name) = path_parts(task.right.path)
  if task.left.path == task.right.path ||
    (
      left_name == right_name &&
      @fs.realpath(left_dir) == @fs.realpath(right_dir)
    ) {
    return settings.identical(
      settings.display_name(0, task.left),
      settings.display_name(1, task.right),
    )
  }
  // Canonical targets cannot distinguish the stored spellings "x" and "./x".
  raise DiffError(
    "unsupported capability: stored symbolic-link targets for " +
    @quoting.shell_name(task.left.name) +
    " and " +
    @quoting.shell_name(task.right.name),
  )
}
