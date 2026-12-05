///|
// Linux and macOS use errno 21 for EISDIR. OsError has no corresponding Kind.
const EISDIR : Int32 = 21

///|
pub fn mode(text : String) -> Int32 raise {
  guard text.length() > 0 &&
    text.length() <= 4 &&
    text.iter().all(ch => ch >= '0' && ch <= '7') else {
    raise Failure("invalid mode: " + text)
  }
  @string.parse_int(text, radix=8)
}

///|
pub fn error_text(error : Error) -> String {
  match error {
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    @os_error.OsError(AlreadyExists, ..) => "File exists"
    @xfs.IOError(message) => message
    _ => error.to_string()
  }
}

///|
pub async fn directory(
  path : String,
  permission : Int32,
  set_existing~ : Bool = true,
  verbose~ : Bool,
) -> Unit {
  let parent = @fsops.dirname(path).trim_end(chars="/").to_owned()
  if !parent.is_empty() && parent != path && parent != "." {
    directory(parent, 0o755, set_existing=false, verbose~)
  }
  let quoted = @quoting.shell_name(path, force=true)
  try @fs.mkdir(path, permission~) catch {
    @os_error.OsError(AlreadyExists, ..) => {
      let kind = @fs.kind(path) catch {
        @os_error.OsError(NotFound, ..) =>
          raise Failure("cannot create directory " + quoted + ": File exists")
        error =>
          raise Failure(
            "cannot create directory " + quoted + ": " + error_text(error),
          )
      }
      guard kind is Directory else {
        let reason = if set_existing {
          "File exists"
        } else {
          "Not a directory"
        }
        raise Failure("cannot create directory " + quoted + ": " + reason)
      }
      if !set_existing {
        return
      }
    }
    error =>
      raise Failure(
        "cannot create directory " + quoted + ": " + error_text(error),
      )
  } noraise {
    _ =>
      if verbose {
        @stdio.stdout.text.write("install: creating directory " + quoted + "\n")
      }
  }
  @fs.chmod(path, permission) catch {
    error =>
      raise Failure(
        "cannot change permissions of " + quoted + ": " + error_text(error),
      )
  }
}

///|
pub async fn file(
  source : String,
  dest : String,
  permission : Int32,
  verbose~ : Bool,
  installed? : Map[String, @xfs.FileIdentity],
) -> Unit {
  let from = @quoting.shell_name(source, force=true)
  let to = @quoting.shell_name(dest, force=true)
  let kind = @fs.kind(source) catch {
    error => raise Failure("cannot stat " + from + ": " + error_text(error))
  }
  match kind {
    Regular => ()
    Directory => raise Failure("omitting directory " + from)
    _ => raise Failure("expected a regular source file: " + source)
  }
  let input = @xfs.open(source, mode=ReadOnly) catch {
    error =>
      raise Failure(
        "cannot open " + from + " for reading: " + error_text(error),
      )
  }
  defer input.close()
  guard input.kind() is Regular else {
    raise Failure("expected a regular source file: " + source)
  }
  let existing = Some(@fs.kind(dest, follow_symlink=false)) catch {
    @os_error.OsError(NotFound, ..) => None
    error => raise Failure("cannot stat " + to + ": " + error_text(error))
  }
  match existing {
    None => ()
    Some(Directory) =>
      raise Failure(
        "cannot overwrite directory " + to + " with non-directory " + from,
      )
    Some(Regular | SymLink) => {
      guard @xfs.identity(dest, follow_symlink=false) is Some(dest_id) &&
        input.identity() is Some(source_id) else {
        raise Failure("file identity unavailable for replacement: " + dest)
      }
      let same_file = if existing == Some(SymLink) {
        guard @xfs.identity(source, follow_symlink=false) is Some(entry_id) else {
          raise Failure("file identity unavailable for replacement: " + dest)
        }
        entry_id == dest_id
      } else {
        dest_id == source_id &&
        (
          @fs.kind(source, follow_symlink=false) is SymLink ||
          !@fsops.distinct_entries(source, dest)
        )
      }
      if same_file {
        raise Failure(from + " and " + to + " are the same file")
      }
      if installed is Some(seen) && seen.get(dest) == Some(dest_id) {
        raise Failure("will not overwrite just-created " + to + " with " + from)
      }
      @xfs.remove_file(dest) catch {
        error => raise Failure("cannot remove " + to + ": " + error_text(error))
      }
      if verbose {
        @stdio.stdout.text.write("removed " + to + "\n")
      }
    }
    Some(_) => raise Failure("unsupported existing destination: " + dest)
  }
  if verbose {
    @stdio.stdout.text.write(from + " -> " + to + "\n")
  }
  let out = @fs.open(
    dest,
    mode=WriteOnly,
    create_mode=CreateNew,
    permission=0o600,
  ) catch {
    error => {
      let reason = match error {
        @os_error.OsError(_, raw_code=EISDIR, ..) if dest.has_suffix("/") =>
          "Not a directory"
        _ => error_text(error)
      }
      raise Failure("cannot create regular file " + to + ": " + reason)
    }
  }
  defer out.close()
  let buffer = FixedArray::make(65536, b'\x00')
  let bytes = buffer.unsafe_reinterpret_as_bytes()
  while input.read_into(buffer.mut_view()) is count && count > 0 {
    out.write(bytes[:count])
  }
  if installed is Some(seen) &&
    @xfs.identity(dest, follow_symlink=false) is Some(id) {
    seen[dest] = id
  }
  @fs.chmod(dest, permission) catch {
    error =>
      raise Failure(
        "cannot change permissions of " + to + ": " + error_text(error),
      )
  }
}
