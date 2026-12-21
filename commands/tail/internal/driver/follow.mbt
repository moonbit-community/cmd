///|
priv struct NameCheck {
  identity : @xfs.FileIdentity
  mut modified : @xfs.Timestamp
  mut unchanged : Int64
}

///|
priv struct RegularFile {
  handle : @xfs.File
  name : NameCheck?
  mut offset : Int64
}

///|
priv enum Input {
  Regular(RegularFile)
  Stream(@fs.File)
  Directory
}

///|
priv enum FollowState {
  Waiting(missing~ : Bool)
  Open(RegularFile)
  Finished
}

///|
fn FollowState::close(self : FollowState) -> Unit {
  if self is Open(file) {
    file.handle.close()
  }
}

///|
/// Check the type before opening a name that could be a FIFO, then verify
/// the acquired handle. Descriptor following never needs a path identity.
async fn open_input(path : String, follow : FollowMode) -> Input {
  match @fs.kind(path) {
    Directory => return Directory
    Regular => ()
    _ if follow is Name => raise Failure("not a regular file")
    _ => return Stream(@fs.open(path, mode=ReadOnly))
  }
  let handle = @xfs.open(path, mode=ReadOnly)
  errdefer handle.close()
  guard handle.kind() is Regular else { raise Failure("not a regular file") }
  let name = if follow is Name {
    guard handle.identity() is Some(identity) else {
      raise Failure("file identity unavailable")
    }
    Some(NameCheck::{ identity, modified: handle.mtime(), unchanged: 0L, })
  } else {
    None
  }
  Regular({ handle, name, offset: 0L, })
}

///|
fn open_message(error : Error) -> String {
  match error {
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    Failure(message) => message
    other => other.to_string()
  }
}

///|
/// Recheck the name once the interval limit has elapsed.
/// Appending to the still-open descriptor restarts the count.
fn RegularFile::recheck(
  self : RegularFile,
  size : Int64,
  limit : Int64,
) -> Bool raise {
  guard self.name is Some(name) else { return false }
  let modified = self.handle.mtime()
  if size != self.offset || modified != name.modified {
    name.modified = modified
    name.unchanged = 0L
    return false
  }
  name.unchanged += 1
  if name.unchanged < limit {
    return false
  }
  name.unchanged = 0L
  true
}

///|
async fn reopen(
  previous : FollowState,
  path : String,
  options : Options,
) -> FollowState {
  let label = @quoting.shell_name(path, force=true)
  let input = open_input(path, options.follow) catch {
    error => {
      if previous is Open(_) {
        @stdio.stderr.text.write(
          "tail: \{label} has become inaccessible: \{open_message(error)}\n",
        )
      }
      previous.close()
      return if options.retry {
        Waiting(missing=error is @os_error.OsError(NotFound, ..))
      } else {
        Finished
      }
    }
  }
  guard input is Regular(file) else {
    if input is Stream(stream) {
      stream.close()
    }
    if previous is Open(_) {
      let suffix = if options.retry { "" } else { "; giving up on this name" }
      @stdio.stderr.text.write(
        "tail: \{label} has been replaced with an untailable file\{suffix}\n",
      )
    }
    previous.close()
    return if options.retry { Waiting(missing=false) } else { Finished }
  }
  errdefer file.handle.close()
  match previous {
    Open(old) => {
      if old.name is Some(name) &&
        file.name is Some(next) &&
        name.identity == next.identity {
        file.handle.close()
        return previous
      }
      @stdio.stderr.text.write(
        "tail: \{label} has been replaced;  following new file\n",
      )
    }
    Waiting(missing=true) =>
      @stdio.stderr.text.write(
        "tail: \{label} has appeared;  following new file\n",
      )
    Waiting(missing=false) =>
      @stdio.stderr.text.write("tail: \{label} has become accessible\n")
    Finished => abort("cannot reopen a finished input")
  }
  previous.close()
  Open(file)
}

///|
/// Drop exited writers so a reused PID cannot keep a different writer alive.
/// PID zero addresses our own process group and always has a member.
async fn writers_alive(writers : Array[Int32]) -> Bool {
  for i = writers.length() - 1; i >= 0; i = i - 1 {
    let pid = writers[i]
    if pid == 0 {
      continue
    }
    ignore(@fs.kind("/proc/\{pid}")) catch {
      @os_error.OsError(NotFound, ..) => ignore(writers.remove(i))
      @os_error.OsError(AccessDenied, ..) => ()
      error => raise error
    }
  }
  !writers.is_empty()
}

///|
async fn follow_files(
  states : Array[FollowState],
  options : Options,
  headers : Headers,
) -> Unit {
  if options.debug {
    @stdio.stderr.text.write("tail: using polling mode\n")
  }
  let buffer : FixedArray[Byte] = FixedArray::make(CHUNK_SIZE, 0)
  // Initial selection already read each descriptor through its observed end.
  // Wait before polling again unless all writers exited. In that case drain
  // their last writes once, without delaying exit by a full interval.
  while !states.all(state => state is Finished) {
    let final_pass = !options.writers.is_empty() &&
      !writers_alive(options.writers)
    if !final_pass {
      @async.sleep(options.interval_ms)
    }
    for index, state in states {
      let path = options.sources[index]
      let known_size = match state {
        Finished => continue
        Waiting(..) => None
        Open(file) => {
          let size = file.handle.size()
          if file.recheck(size, options.max_unchanged) {
            None
          } else {
            Some(size)
          }
        }
      }
      if known_size is None {
        states[index] = reopen(state, path, options)
      }
      guard states[index] is Open(file) else { continue }
      let size = match known_size {
        Some(size) => size
        None => file.handle.size()
      }
      if size < file.offset {
        @stdio.stderr.text.write(
          "tail: \{@quoting.shell_name(path)}: file truncated\n",
        )
        file.offset = 0
      }
      while file.offset < size {
        let amount = (size - file.offset).min(CHUNK_SIZE.to_int64()).to_int()
        let n = file.handle.read_into_at(
          buffer.mut_view(end=amount),
          position=file.offset,
        )
        if n == 0 {
          break
        }
        headers.select(index, path)
        @stdio.stdout.write(buffer.unsafe_reinterpret_as_bytes()[:n])
        file.offset += n.to_int64()
      }
    }
    if final_pass {
      return
    }
  }
  raise Failure("no files remaining")
}
