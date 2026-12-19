///|
priv enum Origin {
  Operands
  Matched
  LeftOnly(String)
  RightOnly(String)
}

///|
priv struct Comparison {
  left : InputPath
  right : InputPath
  origin : Origin
  left_ancestors : Array[String]
  right_ancestors : Array[String]
}

///|
fn kind_name(kind : @fs.FileKind) -> String {
  match kind {
    Directory => "a directory"
    Regular => "a regular file"
    Pipe => "a fifo"
    Socket => "a socket"
    CharDevice => "a character special file"
    BlockDevice => "a block special file"
    SymLink => "a symbolic link"
    Console => "a character special file"
    _ => "an unknown file type"
  }
}

///|
async fn report_types(
  task : Comparison,
  settings : DiffSettings,
  left : @fs.FileKind,
  right : @fs.FileKind,
) -> Int32 {
  let display_left = settings.display_name(0, task.left)
  let display_right = settings.display_name(1, task.right)
  let left_type = file_type_name(task.left, left)
  let right_type = file_type_name(task.right, right)
  settings.output.message(
    "File \{display_left} is \{left_type} while file \{display_right} is \{right_type}\n",
  )
  1
}

///|
async fn compare_path(
  task : Comparison,
  settings : DiffSettings,
  pending : Array[Comparison],
  left_info : InputStatus,
  right_info : InputStatus,
) -> Int32 {
  let allow_left = settings.new_file || settings.unidirectional
  let allow_right = settings.new_file
  let only = match task.origin {
    LeftOnly(parent) if !allow_right => Some((parent, task.left.name))
    RightOnly(parent) if !allow_left => Some((parent, task.right.name))
    _ => None
  }
  if only is Some((parent, path)) {
    let (_, name) = path_parts(path)
    settings.output.message(
      "Only in " +
      @quoting.shell_name(parent) +
      ": " +
      @quoting.shell_name(name) +
      "\n",
    )
    return 1
  }
  let left_error = left_info.problem(allow_left && !(right_info is Absent(_)))
  let right_error = right_info.problem(allow_right && !(left_info is Absent(_)))
  if left_error is Some(reason) && !(task.origin is RightOnly(_)) {
    report_input_error(task.left.name, reason)
  }
  if right_error is Some(reason) && !(task.origin is LeftOnly(_)) {
    report_input_error(task.right.name, reason)
  }
  if left_error is Some(_) || right_error is Some(_) {
    return 2
  }
  let left = left_info.kind()
  let right = right_info.kind()
  match (left, right) {
    (None, Some(SymLink)) => {
      if task.origin is Operands {
        report_input_error(task.right.name, "Too many levels of symbolic links")
      } else {
        report_input_error(task.left.name, "No such file or directory")
      }
      return 2
    }
    (Some(SymLink), None) => {
      report_input_error(task.right.name, "No such file or directory")
      return 2
    }
    (Some(SymLink), Some(SymLink)) => return compare_links(task, settings)
    (Some(SymLink), Some(b)) => return report_types(task, settings, SymLink, b)
    (Some(a), Some(SymLink)) => return report_types(task, settings, a, SymLink)
    _ => ()
  }
  let left_kind = left.unwrap_or(
    if right == Some(Directory) {
      Directory
    } else {
      Regular
    },
  )
  let right_kind = right.unwrap_or(
    if left == Some(Directory) {
      Directory
    } else {
      Regular
    },
  )
  if !(task.origin is Operands) && left_kind != right_kind {
    return report_types(task, settings, left_kind, right_kind)
  }
  if left_kind != Directory {
    if !(task.origin is Operands) {
      match left_kind {
        Pipe | Socket | Unknown =>
          return report_types(task, settings, left_kind, right_kind)
        CharDevice | BlockDevice => {
          if @fs.realpath(task.left.path) == @fs.realpath(task.right.path) {
            return 0
          }
          raise DiffError(
            "unsupported capability: directory device-number comparison",
          )
        }
        _ => ()
      }
    }
    return compare_files(task, settings, left is None, right is None)
  }
  let left_real = if left is Some(_) {
    Some(@fs.realpath(task.left.path))
  } else {
    None
  }
  let right_real = if right is None {
    None
  } else if task.left.path == task.right.path {
    left_real
  } else {
    Some(@fs.realpath(task.right.path))
  }
  if left_real is Some(real) &&
    right_real == Some(real) &&
    !settings.shows_common() {
    return 0
  }
  if settings.format is Merge(_) {
    raise DiffError("-D option not supported with directories")
  }
  if !(task.origin is Operands) && !settings.recursive {
    settings.output.message(
      "Common subdirectories: " +
      @quoting.shell_name(task.left.name) +
      " and " +
      @quoting.shell_name(task.right.name) +
      "\n",
    )
    return 0
  }
  let left_ancestors = task.left_ancestors.copy()
  let right_ancestors = task.right_ancestors.copy()
  if left_real is Some(real) {
    if left_ancestors.contains(real) {
      raise DiffError(
        @quoting.shell_name(task.left.name) + ": recursive directory loop",
      )
    }
    left_ancestors.push(real)
  }
  if right_real is Some(real) {
    if right_ancestors.contains(real) {
      raise DiffError(
        @quoting.shell_name(task.right.name) + ": recursive directory loop",
      )
    }
    right_ancestors.push(real)
  }
  let start = if !(task.origin is Operands) {
    None
  } else {
    settings.starting_file
  }
  let left_names = if left is Some(_) {
    directory_names(task.left.path, settings, start)
  } else {
    []
  }
  // Identically spelled directory operands share a directory handle in GNU
  // diff. When common output is requested, the first scan consumes its entries.
  let right_names = if right is Some(_) &&
    (left is None || task.left.path != task.right.path) {
    directory_names(task.right.path, settings, start)
  } else {
    []
  }
  let pairs = match_directory_names(left_names, right_names)
  for pair in pairs.rev_iter() {
    let (left_name, right_name, origin) = match pair {
      Both(a, b) => (a, b, Origin::Matched)
      Left(a) => (a, a, LeftOnly(task.left.name))
      Right(b) => (b, b, RightOnly(task.right.name))
    }
    pending.push({
      left: task.left.child(left_name),
      right: task.right.child(right_name),
      origin,
      left_ancestors,
      right_ancestors,
    })
  }
  0
}
