///|
priv struct Source {
  reader : @stream.ChunkReader
  file : @fs.File?
}

///|
priv struct Input {
  paths : Array[String]
  mut index : Int32
  mut path : String
  mut source : Source?
  mut buffer : Bytes
  delimiter : Bytes
  read_size : Int32
  mut position : Int32
  mut number : Int32
  mut status : Int32
  output : @stream.BlockWriter
}

///|
fn Input::close(self : Input) -> Unit {
  if self.source is Some({ file: Some(file), .. }) {
    file.close()
  }
  self.source = None
  self.buffer = b""
  self.position = 0
}

///|
fn file_error_message(err : Error) -> String {
  match @stream.transport_cause(err) {
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    cause => cause.to_string()
  }
}

///|
async fn Input::open_next(self : Input) -> Bool {
  self.output.flush()
  while self.index < self.paths.length() {
    self.path = self.paths[self.index]
    self.index += 1
    if self.path == "-" {
      self.source = Some({
        reader: @stream.ChunkReader::new(@stdio.stdin, size=self.read_size),
        file: None,
      })
      return true
    }
    try {
      let file = @fs.open(self.path, mode=ReadOnly)
      self.source = Some({
        reader: @stream.ChunkReader::new(file, size=self.read_size),
        file: Some(file),
      })
      return true
    } catch {
      err => {
        @stdio.stderr.text.write(
          "sed: can't read \{self.path}: \{file_error_message(err)}\n",
        )
        self.status = 2
      }
    }
  }
  false
}

///|
async fn Input::fill(self : Input) -> Bool {
  if self.position < self.buffer.length() {
    return true
  }
  guard self.source is Some({ reader, .. }) else { return false }
  // Commit earlier output before an external read can block or report an error.
  // Already buffered input never introduces a new I/O boundary.
  self.output.flush()
  let chunk = reader.read() catch {
    err => {
      @stdio.stderr.text.write(
        "sed: \{self.path}: \{@stream.transport_cause(err)}\n",
      )
      self.status = 2
      None
    }
  }
  match chunk {
    Some(bytes) => {
      self.buffer = bytes
      self.position = 0
      true
    }
    None => {
      self.close()
      false
    }
  }
}

///|
// EOF lookahead retains at most one bounded chunk, rather than consuming a
// complete next record before n/N can flush their pending append output.
async fn Input::has_next(self : Input) -> Bool {
  for ;; {
    if self.fill() {
      return true
    }
    if !self.open_next() {
      return false
    }
  }
}

///|
fn Input::next_cached(self : Input) -> @stream.RecordView? {
  let first = self.position
  guard first < self.buffer.length() &&
    self.buffer[first:].find(self.delimiter) is Some(length) else {
    return None
  }
  self.position = first + length + 1
  self.number += 1
  Some({ data: self.buffer[first:first + length], terminated: true, })
}

///|
async fn Input::next(self : Input) -> @stream.RecordView? {
  guard self.has_next() else { return None }
  if self.next_cached() is Some(record) {
    return Some(record)
  }
  let first = self.position
  // Complete records borrow the immutable chunk. A spanning record uses one buffer,
  // so fragmented readers do not retain one allocation per input fragment.
  let pending = @buffer.Buffer(capacity=self.buffer.length() - first)
  pending.write_bytesview(self.buffer[first:])
  self.position = self.buffer.length()
  let mut terminated = false
  for ;; {
    guard self.fill() else { break }
    if self.buffer[:].find(self.delimiter) is Some(length) {
      pending.write_bytesview(self.buffer[:length])
      self.position = length + 1
      terminated = true
      break
    }
    pending.write_bytesview(self.buffer[:])
    self.position = self.buffer.length()
  }
  self.number += 1
  Some({ data: pending.to_bytes()[:], terminated, })
}
