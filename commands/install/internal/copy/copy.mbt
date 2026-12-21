///|
// Linux and macOS use errno 21 for EISDIR. OsError has no corresponding Kind.
const EISDIR : Int32 = 21

///|
pub(all) enum Output {
  Quiet
  Verbose
  Debug
}

///|
async fn Output::copy_method(self : Output, opened~ : Bool) -> Unit {
  if self is Debug {
    let description = if opened {
      "copy offload: unsupported, reflink: unsupported, sparse detection: no\n"
    } else {
      "copy offload: unknown, reflink: unknown, sparse detection: unknown\n"
    }
    @stdio.stdout.text.write(description)
  }
}

///|
pub(all) struct FileOptions {
  permission : Int32
  compare : Bool
  output : Output
  backup : @fsops.BackupControl
  suffix : String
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
  existing_bits? : Int32,
  verbose~ : Bool,
) -> Unit {
  let parent = @fsops.dirname(path).trim_end(chars="/").to_owned()
  if !parent.is_empty() && parent != path && parent != "." {
    directory(parent, 0o755, verbose~)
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
        let reason = if existing_bits is Some(_) {
          "File exists"
        } else {
          "Not a directory"
        }
        raise Failure("cannot create directory " + quoted + ": " + reason)
      }
      guard existing_bits is Some(bits) && bits != 0 else { return }
      if (bits & 0o1777) != 0o1777 {
        raise Failure(
          "cannot update " +
          quoted +
          ": partial directory modes require reading existing permissions",
        )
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
const BUFFER_SIZE : Int32 = 65536

///|
// Positioned reads keep the source ready to copy from byte zero on a mismatch.
fn same_contents(source : @xfs.File, dest : String) -> Bool raise {
  let other = @xfs.open(dest, mode=ReadOnly)
  defer other.close()
  if source.size() != other.size() {
    return false
  }
  let left = FixedArray::make(BUFFER_SIZE, b'\x00')
  let right = FixedArray::make(BUFFER_SIZE, b'\x00')
  let a = left.unsafe_reinterpret_as_bytes()
  let b = right.unsafe_reinterpret_as_bytes()
  for position = 0L {
    let count = source.read_into_at(left.mut_view(), position~)
    if count != other.read_into_at(right.mut_view(), position~) ||
      a[:count] != b[:count] {
      return false
    }
    if count < BUFFER_SIZE {
      return true
    }
    continue position + count.to_int64()
  }
}

///|
async fn save_destination(
  source : String,
  source_id : @xfs.FileIdentity,
  dest : String,
  backup : @fsops.BackupControl,
  suffix : String,
) -> String? {
  let to = @quoting.shell_name(dest, force=true)
  // Existing mode checks the simple name even with a numbered history.
  if backup != NumberedBackup {
    let simple = dest + suffix
    let conflict = match @fsops.kind_if_exists(simple) {
      Some(Regular) =>
        @xfs.identity(simple) == Some(source_id) &&
        (
          @fsops.basename(source) == @fsops.basename(simple) ||
          !@fsops.distinct_entries(source, simple)
        )
      Some(SymLink) =>
        @xfs.identity(simple, follow_symlink=false) is Some(id) &&
        @xfs.identity(source, follow_symlink=false) == Some(id) &&
        !@fsops.distinct_entries(source, simple)
      _ => false
    }
    if conflict {
      raise Failure(
        "backing up " +
        to +
        " might destroy source;  " +
        @quoting.shell_name(source, force=true) +
        " not copied",
      )
    }
  }
  let selected = @fsops.select_backup(dest, backup, suffix~) catch {
    @os_error.OsError(_, raw_code=code, ..) =>
      raise @os_error.OsError::from_errno(code, context="cannot backup " + to)
    error => raise error
  }
  guard selected is Some(saved) else { return None }
  // Install leaves hard-linked backup names attached. Exclusive creation
  // reports the collision, unlike ln and mv which need a vacant name.
  @fs.rename(dest, saved.path, replace=saved.replace) catch {
    @os_error.OsError(NotFound, ..) => return None
    @os_error.OsError(_, ..) as error =>
      raise error.wrap_context(_ => "cannot backup " + to)
    error => raise error
  }
  Some(saved.path)
}

///|
async fn restore_destination(
  path : String,
  dest : String,
  created~ : Bool,
  verbose~ : Bool,
) -> Unit {
  let to = @quoting.shell_name(dest, force=true)
  @fs.rename(path, dest, replace=created) catch {
    // A backup rename between two hard links was already a no-op.
    @os_error.OsError(AlreadyExists, ..) if @xfs.identity(
        path,
        follow_symlink=false,
      )
      is Some(id) &&
      @xfs.identity(dest, follow_symlink=false) == Some(id) => ()
    error =>
      raise Failure(
        "cannot un-backup " +
        to +
        ": " +
        error_text(error) +
        " (backup " +
        @quoting.shell_name(path, force=true) +
        ")",
      )
  }
  if verbose {
    @stdio.stdout.text.write(
      @quoting.shell_name(path, force=true) + " -> " + to + " (unbackup)\n",
    )
  }
}

///|
pub async fn file(
  source : String,
  dest : String,
  options : FileOptions,
  installed? : Map[String, @xfs.FileIdentity],
) -> Unit {
  let { permission, compare, output, backup, suffix, } = options
  let verbose = !(output is Quiet)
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
  if compare && existing == Some(Regular) {
    let equal = same_contents(input, dest) catch {
      error =>
        raise Failure(
          "cannot compare " + from + " and " + to + ": " + error_text(error),
        )
    }
    if equal {
      raise Failure(
        "cannot compare " +
        to +
        ": reading permissions and ownership is unavailable",
      )
    }
  }
  let saved = match existing {
    None => None
    Some(Directory) if backup == NoBackup =>
      raise Failure(
        "cannot overwrite directory " + to + " with non-directory " + from,
      )
    Some(Directory) => {
      if verbose {
        @stdio.stdout.text.write(from + " -> " + to + "\n")
      }
      output.copy_method(opened=false)
      raise Failure("cannot create regular file " + to + ": Is a directory")
    }
    Some(kind) if kind is (Regular | SymLink) || backup != NoBackup => {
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
      if backup != NumberedBackup &&
        installed is Some(seen) &&
        seen.get(dest) == Some(dest_id) {
        raise Failure("will not overwrite just-created " + to + " with " + from)
      }
      if backup == NoBackup {
        @xfs.remove_file(dest) catch {
          error =>
            raise Failure("cannot remove " + to + ": " + error_text(error))
        }
        if verbose {
          @stdio.stdout.text.write("removed " + to + "\n")
        }
        None
      } else {
        save_destination(source, source_id, dest, backup, suffix)
      }
    }
    Some(_) => raise Failure("unsupported existing destination: " + dest)
  }
  {
    let mut created = false
    errdefer @async.protect_from_cancel(() => {
      if saved is Some(path) {
        restore_destination(path, dest, created~, verbose~)
      }
    })
    if verbose {
      let note = match saved {
        Some(path) => " (backup: " + @quoting.shell_name(path, force=true) + ")"
        None => ""
      }
      @stdio.stdout.text.write(from + " -> " + to + note + "\n")
    }
    let out = @fs.open(
      dest,
      mode=WriteOnly,
      create_mode=CreateNew,
      permission=0o600,
    ) catch {
      error => {
        output.copy_method(opened=false)
        let reason = match error {
          @os_error.OsError(_, raw_code=EISDIR, ..) if dest.has_suffix("/") =>
            "Not a directory"
          _ => error_text(error)
        }
        raise Failure("cannot create regular file " + to + ": " + reason)
      }
    }
    created = true
    defer out.close()
    let buffer = FixedArray::make(BUFFER_SIZE, b'\x00')
    let bytes = buffer.unsafe_reinterpret_as_bytes()
    while input.read_into(buffer.mut_view()) is count && count > 0 {
      out.write(bytes[:count])
    }
  }
  output.copy_method(opened=true)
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
