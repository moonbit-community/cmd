///|
priv enum Destination {
  File(@fs.File)
  Suspended
  Filter(@io.MemoryPipeWrite, @async.Task[(Int32, Int32?)])
  BrokenPipe(@async.Task[(Int32, Int32?)])
}

///|
priv struct Piece {
  name : String
  mut destination : Destination
}

///|
priv struct Outputs {
  names : Names
  group : @async.TaskGroup
  active : Map[String, Piece]
}

///|
fn Outputs::new(options : Options, group : @async.TaskGroup) -> Outputs {
  { names: Names::new(options), group, active: Map([]), }
}

///|
async fn Outputs::open(self : Outputs) -> Piece {
  let name = self.names.next()
  if self.names.options.verbose {
    let bytes = @utf8.encode(name)
    if self.names.options.filter is Some(_) {
      @stdio.stdout.text.write(
        "executing with FILE=\{@quoting.shell_escape(bytes[:])}\n",
      )
    } else {
      @stdio.stdout.text.write(
        "creating file \{@quoting.shell_escape(bytes[:], force=true)}\n",
      )
    }
  }
  let destination = if self.names.options.filter is Some(source) {
    let (reader, writer) = @io.memory_pipe()
    let environment = @env.get_env_vars()
    environment["FILE"] = name
    let task = self.group.spawn(() => {
      defer reader.close()
      let session = @shell.Session::new(
        name="split-filter",
        env=environment,
        input=reader,
        output=@stdio.stdout,
        error=@stdio.stderr,
      )
      let status = session.run(source) catch {
        @shell.ShellError(message) => {
          @stdio.stderr.text.write("sh: \{message}\n")
          2
        }
        error => raise error
      }
      (status, session.last_signal())
    })
    Filter(writer, task)
  } else {
    let file = @fs.open(name, mode=WriteOnly, create_mode=CreateNew) catch {
      @os_error.OsError(AlreadyExists, ..) =>
        raise SplitError(1, "existing output is unsupported: \{name}")
      error => raise error
    }
    File(file)
  }
  let piece : Piece = { name, destination, }
  self.active[name] = piece
  piece
}

///|
async fn Piece::write(self : Piece, bytes : BytesView) -> Unit {
  match self.destination {
    File(file) => file.write(bytes)
    Suspended => {
      let file = @fs.open(
        self.name,
        mode=WriteOnly,
        create_mode=OpenExisting,
        append=true,
      )
      self.destination = File(file)
      file.write(bytes)
    }
    Filter(writer, task) =>
      writer.write(bytes) catch {
        @io.WriterError::TransportError(@io.PipeClosed, ..) => {
          writer.close()
          self.destination = BrokenPipe(task)
        }
        error => raise error
      }
    BrokenPipe(_) => ()
  }
}

///|
fn Piece::suspend(self : Piece) -> Unit {
  if self.destination is File(file) {
    file.close()
    self.destination = Suspended
  }
}

///|
fn Piece::close(self : Piece) -> @async.Task[(Int32, Int32?)]? {
  match self.destination {
    File(file) => {
      file.close()
      None
    }
    Suspended => None
    Filter(writer, task) => {
      writer.close()
      Some(task)
    }
    BrokenPipe(task) => Some(task)
  }
}

///|
async fn Outputs::finish(self : Outputs, piece : Piece) -> Unit {
  self.active.remove(piece.name)
  if piece.close() is Some(task) {
    let (status, signal) = task.wait()
    if status != 0 && !(status == 141 && signal == Some(13)) {
      let name = @quoting.shell_escape(@utf8.encode(piece.name)[:], colon=true)
      raise SplitError(
        status,
        "with FILE=\{name}, exit \{status} from command: \{self.names.options.filter.unwrap()}",
      )
    }
  }
}

///|
fn Outputs::close(self : Outputs) -> Unit {
  for piece in self.active.values() {
    ignore(piece.close())
  }
}

///|
async fn write_piece(
  outputs : Outputs,
  piece : Ref[Piece?],
  bytes : BytesView,
) -> Unit {
  if bytes.is_empty() {
    return
  }
  if piece.val is None {
    piece.val = Some(outputs.open())
  }
  piece.val.unwrap().write(bytes)
}

///|
async fn finish_piece(
  outputs : Outputs,
  piece : Ref[Piece?],
  elide : Bool,
) -> Unit {
  if piece.val is None && !elide {
    piece.val = Some(outputs.open())
  }
  if piece.val is Some(value) {
    outputs.finish(value)
    piece.val = None
  }
}
