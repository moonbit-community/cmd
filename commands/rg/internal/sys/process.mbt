///|
pub struct Process {
  priv reader : @io.MemoryReader
  priv child : @process.Process
  priv failure : Ref[Error?]
  priv stderr : @buffer.Buffer
  priv complete : Ref[Bool]
  priv changed : @cond_var.Cond
  priv mut eof : Bool
  priv mut closed : Bool
}

///|
#derive(Debug, Eq)
pub(all) struct ProcessOutput {
  status : Int32
  stdout : Bytes
  stderr : Bytes
}

///|
pub async fn Process::spawn(
  program : String,
  args : Array[String],
  stdin_path? : String,
) -> Process {
  let child = Ref(None)
  let failure = Ref(None)
  let complete = Ref(false)
  let started = Ref(false)
  let changed = @cond_var.Cond()
  let stderr = @buffer.Buffer()
  let reader = @io.MemoryReader(output => {
    defer {
      complete.val = true
      changed.broadcast()
    }
    started.val = true
    try
      @async.with_task_group() <| group => {
        let process = @process.spawn(
          group,
          program,
          args,
          stdin?=stdin_path.map(path => @process.ProcessInput::FromFile(path)),
          stdout=Collect,
          stderr=Collect,
          no_wait=true,
          cancel_handler=@process.hard_cancel(),
        )
        child.val = Some(process)
        changed.broadcast()
        defer process.stdout.close()
        group.spawn_bg() <| () => {
          defer process.stderr.close()
          while process.stderr.read() is Some(chunk) {
            stderr.write_bytesview(chunk)
          }
        }
        output.write_reader(process.stdout)
        ignore(process.wait())
      }
    catch {
      error => {
        failure.val = Some(error)
        changed.broadcast()
      }
    }
  })
  errdefer {
    reader.close()
    @async.protect_from_cancel() <| () => {
      while started.val && !complete.val {
        changed.wait()
      }
    }
  }
  while child.val is None && !complete.val {
    changed.wait()
  }
  guard child.val is Some(process) else {
    raise from_error(
      failure.val.unwrap_or(IoError::other(Other, "preprocessor did not start")),
    )
  }
  {
    reader,
    child: process,
    failure,
    stderr,
    complete,
    changed,
    eof: false,
    closed: false,
  }
}

///|
pub async fn Process::read(
  self : Process,
  buf : FixedArray[Byte],
  start : Int32,
  len : Int32,
) -> Int32 {
  if self.closed || len == 0 {
    return 0
  }
  let count = self.reader.read_into(buf.mut_view(start~, end=start + len))
  if count == 0 {
    self.eof = true
  }
  count
}

///|
pub async fn Process::finish(self : Process) -> (Int32, Bytes) nocancel {
  if !self.closed {
    self.closed = true
    if !self.eof {
      self.reader.close()
    }
  }
  @async.protect_from_cancel() <| () => {
    while !self.complete.val {
      self.changed.wait()
    }
    let status = self.child.try_wait().unwrap_or(-1)
    if self.eof && self.failure.val is Some(error) {
      raise from_error(error)
    }
    (status, self.stderr.to_bytes())
  }
}

///|
pub async fn run_command(
  program : String,
  args : Array[String],
  stdin_path? : String,
) -> ProcessOutput {
  let child = Process::spawn(program, args, stdin_path?)
  errdefer ignore(child.finish())
  let stdout = @buffer.Buffer()
  let chunk = FixedArray::make(65536, b'\x00')
  for ;; {
    let count = child.read(chunk, 0, chunk.length())
    if count == 0 {
      break
    }
    stdout.write_bytesview(chunk.unsafe_reinterpret_as_bytes()[:count])
  }
  let (status, stderr) = child.finish()
  { status, stdout: stdout.to_bytes(), stderr, }
}
