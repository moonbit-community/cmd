///|
priv struct Jobserver {
  reader : &@io.BinaryReader
  writer : &@io.BinaryWriter
  close_handles : () -> Unit
  implicit : @semaphore.Semaphore
  acquiring : @async.Mutex
}

///|
async fn Jobserver::open(authentication : String) -> Jobserver {
  if !authentication.has_prefix("fifo:") {
    raise MakeError(
      "jobserver descriptor pipes and named semaphores require public descriptor-import or semaphore APIs; use FIFO authentication",
    )
  }
  let path = authentication[5:].to_owned()
  if path == "" {
    raise MakeError("jobserver FIFO path is empty")
  }
  if @async.platform is Windows {
    raise MakeError("FIFO jobserver inheritance is unavailable on Windows")
  }
  if @fs.kind(path) != Pipe {
    raise MakeError("jobserver authentication does not name a FIFO")
  }
  let reader = @fs.open(path, mode=ReadOnly, create_mode=OpenExisting)
  errdefer reader.close()
  if reader.kind() != Pipe {
    raise MakeError("jobserver FIFO changed while opening")
  }
  let writer = @fs.open(path, mode=WriteOnly, create_mode=OpenExisting)
  errdefer writer.close()
  if writer.kind() != Pipe {
    raise MakeError("jobserver FIFO changed while opening")
  }
  {
    reader,
    writer,
    close_handles: () => {
      reader.close()
      writer.close()
    },
    implicit: @semaphore.Semaphore(1),
    acquiring: @async.Mutex(),
  }
}

///|
fn Jobserver::close(self : Jobserver) -> Unit {
  (self.close_handles)()
}

///|
async fn[T] Jobserver::with_slot(self : Jobserver, action : async () -> T) -> T {
  // Only one read can wait on this handle. The implicit slot is raced against
  // the FIFO so a child finishing can unblock work even when no token arrives.
  self.acquiring.acquire()
  let mut locked = true
  defer (if locked { self.acquiring.release() })
  let mut implicit_owned = false
  let mut token : Bytes? = None
  defer @async.protect_from_cancel(() => {
    if implicit_owned {
      self.implicit.release()
    }
    if token is Some(value) {
      token = None
      self.writer.write(value)
    }
  })
  @async.any([
    () => {
      self.implicit.acquire()
      implicit_owned = true
    },
    () => {
      let byte = FixedArray::make(1, b'\x00')
      if self.reader.read_into(byte.mut_view()) != 1 {
        raise MakeError("jobserver FIFO ended while waiting for a token")
      }
      token = Some(byte.unsafe_reinterpret_as_bytes())
    },
  ])
  // Both waiters may acquire before cancellation is observed. Keep the free
  // implicit slot and return the exact extra byte before starting the recipe.
  if implicit_owned && token is Some(value) {
    token = None
    @async.protect_from_cancel(() => self.writer.write(value))
  }
  locked = false
  self.acquiring.release()
  action()
}
