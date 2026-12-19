///|
fn separator(char : UInt16) -> Bool {
  char.to_int() == 47 || (@async.platform is Windows && char.to_int() == 92)
}

///|
fn path_parts(path : String) -> (String, String) {
  let mut last = -1
  for i in 0..<path.length() {
    if separator(path[i]) {
      last = i
    }
  }
  if last < 0 {
    (".", path)
  } else {
    (
      if last == 0 {
        path[0:1].to_owned()
      } else {
        path[:last].to_owned()
      },
      path[last + 1:].to_owned(),
    )
  }
}

///|
fn join_path(parent : String, name : String) -> String {
  parent + (if parent.has_suffix("/") { "" } else { "/" }) + name
}

///|
priv struct InputPath {
  name : String
  path : String
}

///|
priv enum LookupDirectory {
  WorkingDirectory
  OpenDirectory(String)
  ClosedDirectory
}

///|
// A directory opened for a top-level file/directory comparison remains the
// lookup directory for that side's later operands in GNU diffutils 3.12.
fn InputPath::operand(name : String, directory : LookupDirectory) -> InputPath {
  let path = match directory {
    OpenDirectory(dir) if name != "-" && !name.is_empty() => {
      let mut end = name.length()
      while end > 0 && separator(name[end - 1]) {
        end -= 1
      }
      let mut start = end
      while start > 0 && !separator(name[start - 1]) {
        start -= 1
      }
      if end == 0 {
        name
      } else {
        join_path(dir, name[start:].to_owned())
      }
    }
    _ => name
  }
  { name, path, }
}

///|
fn InputPath::child(self : InputPath, child : String) -> InputPath {
  let name = join_path(self.name, child)
  {
    name,
    path: if self.name == self.path {
      name
    } else {
      join_path(self.path, child)
    },
  }
}

///|
priv struct OperandBatch {
  mut left_dir : LookupDirectory
  mut right_dir : LookupDirectory
  mut stdin_closed : Bool
}

///|
async fn report_input_error(name : String, reason : String) -> Unit {
  @stdio.stderr.text.write(
    "diff: " + @quoting.shell_name(name) + ": " + reason + "\n",
  )
}

///|
priv enum InputStatus {
  Found(@fs.FileKind)
  Absent(String)
  Unavailable(String)
}

///|
fn InputStatus::kind(self : InputStatus) -> @fs.FileKind? {
  if self is Found(kind) {
    Some(kind)
  } else {
    None
  }
}

///|
fn InputStatus::problem(self : InputStatus, allow_missing : Bool) -> String? {
  match self {
    Absent(reason) if !allow_missing => Some(reason)
    Unavailable(reason) => Some(reason)
    _ => None
  }
}

///|
async fn file_status(path : String, follow_links : Bool) -> InputStatus {
  if path == "-" {
    return Found(Regular)
  }
  if path.is_empty() {
    return Absent("No such file or directory")
  }
  try @fs.kind(path, follow_symlink=follow_links) catch {
    @os_error.OsError(NotFound, ..) => {
      // Windows can report PATH_NOT_FOUND for a regular file used as a
      // directory. Inspect the failing path's parents to distinguish ENOTDIR.
      if @async.platform is Windows {
        let mut child = path
        for ;; {
          let (parent, _) = path_parts(child)
          if parent == child || parent == "." {
            break
          }
          try @fs.kind(parent) catch {
            @os_error.OsError(NotDirectory, ..) =>
              return Absent("Not a directory")
            @os_error.OsError(NotFound, ..) => child = parent
            _ => break
          } noraise {
            Directory => break
            _ => return Absent("Not a directory")
          }
        }
      }
      Absent("No such file or directory")
    }
    @os_error.OsError(NotDirectory, ..) => Absent("Not a directory")
    @os_error.OsError(AccessDenied, ..) => Unavailable("Permission denied")
    err => Unavailable(err.to_string())
  } noraise {
    kind => Found(kind)
  }
}

///|
async fn LookupDirectory::status(
  self : LookupDirectory,
  input : InputPath,
  follow_links : Bool,
) -> InputStatus {
  if self is ClosedDirectory && input.name != "-" && !input.name.is_empty() {
    Unavailable("Bad file descriptor")
  } else {
    file_status(input.path, follow_links)
  }
}

///|
async fn OperandBatch::compare(
  self : OperandBatch,
  left_name : String,
  right_name : String,
  settings : DiffSettings,
) -> Int32 {
  let mut left = InputPath::operand(left_name, self.left_dir)
  let mut right = if left_name == right_name {
    left
  } else {
    InputPath::operand(right_name, self.right_dir)
  }
  let closed = self.stdin_closed
  if left_name == "-" || right_name == "-" {
    self.stdin_closed = true
  }
  if closed && left_name == "-" {
    // GNU reports a failed stat and, if neither input reopened fd 0, a
    // separate error from closing it at the end of this comparison.
    @stdio.stderr.text.write("diff: -: Bad file descriptor\n")
    let right_info = self.right_dir.status(right, settings.follow_links)
    if right_info.problem(settings.new_file) is Some(reason) {
      report_input_error(right_name, reason)
    }
    if right_name == "-" || !(right_info is Found(_)) {
      @stdio.stderr.text.write("diff: -: Bad file descriptor\n")
    }
    return 2
  }
  let mut left_info = self.left_dir.status(left, settings.follow_links)
  if left_name == right_name {
    match left_info {
      Absent(_) if settings.new_file || settings.unidirectional => {
        @stdio.stderr.text.write(
          "diff: " + @quoting.shell_name(left_name) + "\n",
        )
        return 2
      }
      Absent(reason) | Unavailable(reason) => {
        report_input_error(left_name, reason)
        return 2
      }
      _ => ()
    }
  }
  // After diff closes stdin, opening the next left-hand file can give it
  // descriptor zero. A following right-hand '-' then refers to that file.
  if closed && right_name == "-" {
    if !(left_info is Found(_)) {
      if left_info.problem(settings.new_file || settings.unidirectional)
        is Some(reason) {
        report_input_error(left_name, reason)
      }
      @stdio.stderr.text.write("diff: -: Bad file descriptor\n")
      return 2
    }
    right = { name: right_name, path: left.path, }
  }
  let mut right_info = if left_name == right_name ||
    (closed && right_name == "-") {
    left_info
  } else {
    self.right_dir.status(right, settings.follow_links)
  }
  // With a missing first operand GNU skips the second stat. Reading an
  // existing directory as the second file then fails, even with -rN.
  if left_info is Absent(_) &&
    right_info is Found(Directory) &&
    (settings.new_file || settings.unidirectional) {
    report_input_error(right.name, "Is a directory")
    return 2
  }
  if left_info is Found(Directory) &&
    right_info is Found(kind) &&
    kind != Directory {
    if right_name == "-" {
      raise DiffError("cannot compare '-' to a directory")
    }
    let (child, directory) = left.file_in_directory(
      path_parts(right_name).1,
      settings,
    )
    self.left_dir = directory
    left = child
    left_info = file_status(left.path, settings.follow_links)
  } else if right_info is Found(Directory) &&
    left_info is Found(kind) &&
    kind != Directory {
    if left_name == "-" || closed {
      raise DiffError("cannot compare '-' to a directory")
    }
    let (child, directory) = right.file_in_directory(
      path_parts(left_name).1,
      settings,
    )
    self.right_dir = directory
    right = child
    right_info = file_status(right.path, settings.follow_links)
  }
  let pending : Array[Comparison] = [
    { left, right, origin: Operands, left_ancestors: [], right_ancestors: [], },
  ]
  let mut status = 0
  while pending.pop() is Some(task) {
    let result = try {
      let (l, r) = if !(task.origin is Operands) {
        (
          if !(task.origin is RightOnly(_)) {
            file_status(task.left.path, settings.follow_links)
          } else {
            Absent("No such file or directory")
          },
          if !(task.origin is LeftOnly(_)) {
            file_status(task.right.path, settings.follow_links)
          } else {
            Absent("No such file or directory")
          },
        )
      } else {
        (left_info, right_info)
      }
      compare_path(task, settings, pending, l, r)
    } catch {
      DiffError(message) => {
        @stdio.stderr.text.write("diff: \{message}\n")
        2
      }
      err => {
        @stdio.stderr.text.write("diff: \{diagnostic(err)}\n")
        2
      }
    }
    status = status.max(result)
  }
  status
}
