///|
fn[T] inspect_descriptor(
  fd : Int32,
  from_path : (String) -> T raise,
  from_handle : (@file.File) -> T raise,
) -> T raise {
  guard fd >= 0 && fd <= 2 else {
    raise TerminalError(2, "unsupported descriptor")
  }
  let dir = match @async.platform {
    // Procfs provides metadata without reopening pipes or sockets.
    Linux => "/proc/self/fd/"
    MacOS => "/dev/fd/"
    _ => raise TerminalError(2, "descriptor inspection is unavailable")
  }
  if @async.platform is MacOS {
    // Darwin fdescfs path metadata describes the descriptor node. Opening it
    // duplicates the existing description and exposes the underlying file kind.
    let handle = @file.open(
      dir + fd.to_string(),
      mode=if fd == 0 { ReadOnly } else { WriteOnly },
    )
    defer handle.close()
    from_handle(handle)
  } else {
    from_path(dir + fd.to_string())
  }
}

///|
/// Inspect a standard descriptor without consuming any bytes.
pub fn descriptor_kind(fd : Int32) -> @file.FileKind raise {
  inspect_descriptor(fd, path => @file.kind(path), handle => handle.kind())
}

///|
/// Identity of redirected input on hosts exposing inherited descriptors.
pub fn stdin_identity() -> @file.FileIdentity? raise {
  if @async.platform is Windows {
    return None
  }
  inspect_descriptor(0, path => @file.identity(path), handle => {
    handle.identity()
  })
}

///|
/// Flush file data written through stdout. Pipes, sockets and terminals have
/// no file data to synchronize. Keep the inherited descriptor open.
pub fn sync_stdout() -> Unit raise {
  inspect_descriptor(
    1,
    path => {
      let mode : @file.Mode = match @file.kind(path) {
        Directory => ReadOnly
        Regular | BlockDevice => WriteOnly
        _ => return
      }
      let file = @file.open(path, mode~, create_mode=OpenExisting)
      defer file.close()
      file.sync(only_data=true)
    },
    file => {
      if file.kind() is (Regular | BlockDevice | Directory) {
        file.sync(only_data=true)
      }
    },
  )
}

///|
fn regular_stdin(
  from_path : (String) -> Int64 raise,
  from_handle : (@file.File) -> Int64 raise,
) -> Int64? raise {
  inspect_descriptor(
    0,
    path => {
      if @file.kind(path) is Regular {
        Some(from_path(path))
      } else {
        None
      }
    },
    handle => {
      if handle.kind() is Regular {
        Some(from_handle(handle))
      } else {
        None
      }
    },
  )
}

///|
/// Size used to format counts for a redirected regular file. Leaves stdin in place.
pub fn regular_stdin_size() -> Int64? raise {
  regular_stdin(path => @file.file_size(path), handle => handle.size())
}

///|
/// Modification time of a redirected regular input, in Unix seconds.
pub fn regular_stdin_mtime() -> Int64? raise {
  regular_stdin(path => @file.mtime(path).sec(), handle => handle.mtime().sec())
}

///|
/// Files, pipes, sockets and block devices cannot be terminals. A character
/// device requires an actual terminal ioctl before its status is known.
pub fn require_redirected(fd : Int32) -> Unit raise {
  match descriptor_kind(fd) {
    Regular | Directory | Pipe | Socket | BlockDevice => ()
    _ => raise TerminalError(2, "terminal device identity is unavailable")
  }
}
