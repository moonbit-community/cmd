///|
/// Distinguish existing directory entries when their file identities match.
pub async fn distinct_entries(source : String, destination : String) -> Bool {
  let src_parent = dirname(source)
  let dst_parent = dirname(destination)
  guard @xfs.identity(src_parent) is Some(left) &&
    @xfs.identity(dst_parent) is Some(right) else {
    raise FsOpError("cannot identify the containing directories")
  }
  if left != right {
    return true
  }
  let src_name = basename(source)
  let dst_name = basename(destination)
  if src_name == dst_name {
    return false
  }
  // Case-folding and Unicode normalization can map different spellings to one
  // entry. Require both names in the parent before detaching a hard-link alias.
  let names = @fs.readdir(src_parent, include_hidden=true, sort=false)
  names.contains(src_name) && names.contains(dst_name)
}

///|
async fn require_transfer_directory(
  path : String,
  label : String,
) -> Unit raise FsOpError {
  let kind = @fs.kind(@platform.normalize_input_separators(path)) catch {
    error =>
      raise FsOpError(
        label +
        " " +
        @quoting.shell_name(path, force=true) +
        ": " +
        @pathresolve.error_text(error),
      )
  }
  guard kind == Directory else {
    raise FsOpError(
      label + " " + @quoting.shell_name(path, force=true) + ": Not a directory",
    )
  }
}

///|
/// Determine whether a two-operand transfer enters an existing directory link.
/// A dangling link is still a destination entry that can be replaced.
pub async fn transfer_destination_kind(
  path : String,
  follow_directory_link~ : Bool,
) -> @fs.FileKind? {
  let kind = kind_if_exists(path)
  if follow_directory_link && kind == Some(SymLink) {
    Some(@fs.kind(path)) catch {
      @os_error.OSError(_) as error if error.is_ENOENT() => kind
      error => raise error
    }
  } else {
    kind
  }
}

///|
/// Resolve cp/mv source operands and an explicitly selected target directory.
pub async fn transfer_operands(
  command : String,
  operands : Array[String],
  directories : Array[String],
  no_target_directory~ : Bool,
) -> (ArrayView[String], String) raise FsOpError {
  let hint = "\nTry '" + command + " --help' for more information."
  guard directories.length() <= 1 else {
    raise FsOpError("multiple target directories specified")
  }
  if operands.is_empty() {
    raise FsOpError("missing file operand" + hint)
  }
  if directories.get(0) is Some(path) {
    guard !no_target_directory else {
      raise FsOpError(
        "cannot combine --target-directory (-t) and --no-target-directory (-T)",
      )
    }
    require_transfer_directory(path, "target directory")
    (operands[:], path)
  } else {
    guard operands.length() >= 2 else {
      raise FsOpError(
        "missing destination file operand after " +
        @quoting.shell_name(operands[0], force=true) +
        hint,
      )
    }
    if no_target_directory && operands.length() > 2 {
      raise FsOpError(
        "extra operand " + @quoting.shell_name(operands[2], force=true) + hint,
      )
    }
    let destination = operands[operands.length() - 1]
    if operands.length() > 2 {
      require_transfer_directory(destination, "target")
    }
    (operands[:operands.length() - 1], destination)
  }
}

///|
/// Strip source separators without changing POSIX, drive or UNC roots.
pub fn strip_source_slashes(path : String) -> String {
  let windows = @platform.is_windows()
  let root_length = if windows {
    @platform.windows_root(@platform.normalize_input_separators(path)).length()
  } else if path.has_prefix("/") {
    1
  } else {
    0
  }
  let end = path
    .trim_end(chars=if windows { "/\\" } else { "/" })
    .length()
    .max(root_length)
  path[:end].to_owned()
}
