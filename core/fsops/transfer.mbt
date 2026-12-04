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
    let kind = @fs.kind(@platform.normalize_input_separators(path)) catch {
      err => {
        let reason = match err {
          @os_error.OSError(_) as e if e.is_ENOENT() =>
            "No such file or directory"
          @os_error.OSError(_) as e if e.is_ENOTDIR() => "Not a directory"
          @os_error.OSError(_) as e if e.is_EACCES() => "Permission denied"
          _ => err.to_string()
        }
        raise FsOpError("target directory '\{path}': \{reason}")
      }
    }
    guard kind == Directory else {
      raise FsOpError("target directory '\{path}': Not a directory")
    }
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
    (operands[:operands.length() - 1], operands[operands.length() - 1])
  }
}

///|
/// Strip source separators without changing POSIX, drive or UNC roots.
pub fn strip_source_slashes(path : String) -> String {
  let windows = @platform.is_windows()
  let root_length = if windows {
    @win32.Path(@platform.normalize_input_separators(path)).root().length()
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
