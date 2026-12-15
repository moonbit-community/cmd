///|
pub struct Numbers {
  inode : UInt64?
  mount_id : String
}

///|
fn parse_descriptor(text : String, own_inode : Bool) -> Numbers raise {
  let mut inode = None
  let mut mount_id = None
  for line in text.split("\n") {
    if line.split_once(":") is Some((key, value)) {
      match key {
        "ino" if own_inode =>
          inode = Some(@string.parse_uint64(value.trim(), radix=10))
        "mnt_id" => mount_id = Some(value.trim().to_owned())
        _ => ()
      }
    }
  }
  guard mount_id is Some(id) && !id.is_empty() else {
    fail("missing mount ID in fdinfo")
  }
  { inode, mount_id: id, }
}

///|
fn same_file(fd : String, id : @xfs.FileIdentity) -> Bool {
  (@xfs.identity("/proc/self/fd/" + fd) == Some(id)) catch {
    // Directory iteration itself leaves an entry which has already closed.
    @xfs.IOError(_) => false
  }
}

///|
/// Read Linux fdinfo for a pinned file or directory, verifying the descriptor
/// by identity. Physical links and special files use the containing mount
/// without opening the entry and have no inode available.
pub async fn numbers(path : String, kind : @fs.FileKind) -> Numbers {
  read_numbers(
    path,
    match kind {
      Regular | Directory => Direct
      SymLink => PhysicalLink
      _ => Special
    },
  )
}

///|
/// The core async API and the standalone async module have distinct FileKind types.
pub async fn file_numbers(path : String, kind : @core_fs.FileKind) -> Numbers {
  read_numbers(
    path,
    match kind {
      Regular | Directory => Direct
      SymLink => PhysicalLink
      _ => Special
    },
  )
}

///|
priv enum Source {
  Direct
  PhysicalLink
  Special
}

///|
async fn read_numbers(path : String, entry : Source) -> Numbers {
  let source = match entry {
    Direct => path
    PhysicalLink => @path.Path(path).dirname().to_string()
    Special => @path.Path(@fs.realpath(path)).dirname().to_string()
  }
  let file = @xfs.open(source, mode=ReadOnly)
  defer file.close()
  guard file.identity() is Some(id) else {
    raise @os_error.OSError(@os_error.errno_ENOTSUP, context=path)
  }
  for fd in @fs.readdir("/proc/self/fd", sort=false) {
    guard same_file(fd, id) else { continue }
    let text = @fs.read_file("/proc/self/fdinfo/" + fd).text() catch {
      @os_error.OSError(_) as error if error.is_ENOENT() => continue
      error => raise error
    }
    if same_file(fd, id) {
      return parse_descriptor(text, entry is Direct)
    }
  }
  raise @os_error.OSError(@os_error.errno_ENOTSUP, context=path)
}
