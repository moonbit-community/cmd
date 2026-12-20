///|
/// `Last(n)` selects the final n units; `FromStart(k)` selects from the k-th
/// unit (1-based) to the end, mirroring tail's `-n +K` syntax.
priv enum CountSpec {
  Last(Int64)
  FromStart(Int64)
}

///|
const CHUNK_SIZE : Int32 = 65536

///|
fn count_newlines(chunk : Bytes, delimiter~ : Byte = b'\n') -> Int32 {
  @bytesearch.count_byte(chunk[:], delimiter)
}

///|
/// Stream file bytes in [start, end) to stdout in fixed-size chunks.
async fn stream_range(
  read_at : async (Int32, Int64) -> Bytes,
  start : Int64,
  end : Int64,
) -> Unit {
  let mut pos = start
  while pos < end {
    let len = if end - pos < CHUNK_SIZE.to_int64() {
      (end - pos).to_int()
    } else {
      CHUNK_SIZE
    }
    @stdio.stdout.write(read_at(len, pos))
    pos += len.to_int64()
  }
}

///|
/// GNU-style tail for seekable files: find the start of the selection by
/// scanning backward (or forward for +K) in fixed-size chunks, then stream
/// it out. Memory stays bounded by the chunk size for any file size.
async fn tail_file(
  size : Int64,
  read_at : async (Int32, Int64) -> Bytes,
  spec : CountSpec,
  bytes_mode : Bool,
  delimiter~ : Byte = b'\n',
) -> Int64 {
  if bytes_mode {
    let start : Int64 = match spec {
      Last(n) => if n >= size { 0 } else { size - n }
      FromStart(k) => if k - 1 > size { size } else { k - 1 }
    }
    stream_range(read_at, start, size)
    return size
  }
  match spec {
    Last(n) => {
      if n <= 0 || size == 0 {
        return size
      }
      let mut newlines : Int64 = 0
      let mut start : Int64 = 0
      let mut found = false
      let mut pos = size
      let mut at_file_end = true
      while pos > 0 && !found {
        let len = if pos < CHUNK_SIZE.to_int64() {
          pos.to_int()
        } else {
          CHUNK_SIZE
        }
        let chunk = read_at(len, pos - len.to_int64())
        let mut idx = chunk.length() - 1
        if at_file_end && chunk[idx] == delimiter {
          // The trailing newline terminates the last line rather than
          // starting an empty one.
          idx -= 1
        }
        at_file_end = false
        while idx >= 0 {
          if chunk[idx] == delimiter {
            newlines += 1
            if newlines == n {
              start = pos - len.to_int64() + idx.to_int64() + 1
              found = true
              break
            }
          }
          idx -= 1
        }
        pos -= len.to_int64()
      }
      stream_range(read_at, start, size)
      size
    }
    FromStart(k) => {
      if k <= 1 {
        stream_range(read_at, 0, size)
        return size
      }
      // Scan forward for the (k-1)-th newline, then stream the rest.
      let mut seen : Int64 = 0
      let mut pos : Int64 = 0
      while pos < size {
        let len = if size - pos < CHUNK_SIZE.to_int64() {
          (size - pos).to_int()
        } else {
          CHUNK_SIZE
        }
        let chunk = read_at(len, pos)
        for i in 0..<chunk.length() {
          if chunk[i] == delimiter {
            seen += 1
            if seen == k - 1 {
              stream_range(read_at, pos + i.to_int64() + 1, size)
              return size
            }
          }
        }
        pos += len.to_int64()
      }
      size
    }
  }
}

///|
/// Tail an unseekable stream (stdin, pipes). `Last` keeps a ring of chunks
/// holding just the bytes of the selection, so memory is bounded by the
/// output size plus one chunk; `FromStart` writes through once the start
/// point has passed, buffering nothing.
async fn tail_stream(
  r : &@io.BinaryReader,
  spec : CountSpec,
  bytes_mode : Bool,
  delimiter~ : Byte = b'\n',
) -> Unit {
  let chunks = @stream.ChunkReader::new(r, size=CHUNK_SIZE)
  match spec {
    Last(n) => {
      if n <= 0 {
        // Drain the input like GNU tail, producing no output.
        while true {
          if chunks.read() is None {
            break
          }
        }
        return
      }
      let window = TailWindow::new()
      while chunks.read() is Some(chunk) {
        window.push(chunk, n, bytes_mode, delimiter)
      }
      window.write(@stdio.stdout)
    }
    FromStart(k) =>
      if bytes_mode {
        let mut to_skip : Int64 = if k > 1 { k - 1 } else { 0 }
        for ;; {
          match chunks.read() {
            Some(chunk) =>
              if to_skip >= chunk.length().to_int64() {
                to_skip -= chunk.length().to_int64()
              } else if to_skip > 0 {
                @stdio.stdout.write(chunk[to_skip.to_int():])
                to_skip = 0
              } else {
                @stdio.stdout.write(chunk)
              }
            None => break
          }
        }
      } else {
        let mut remaining : Int64 = if k > 1 { k - 1 } else { 0 }
        for ;; {
          match chunks.read() {
            Some(chunk) => {
              if remaining == 0 {
                @stdio.stdout.write(chunk)
                continue
              }
              for i in 0..<chunk.length() {
                if chunk[i] == delimiter {
                  remaining -= 1
                  if remaining == 0 {
                    @stdio.stdout.write(chunk[i + 1:])
                    break
                  }
                }
              }
            }
            None => break
          }
        }
      }
  }
}

///|
priv struct Headers {
  enabled : Bool
  mut last : Int32
}

///|
async fn Headers::select(self : Headers, index : Int32, path : String) -> Unit {
  guard self.enabled && self.last != index else { return }
  let label = if path == "-" { "standard input" } else { path }
  let prefix = if self.last < 0 { "" } else { "\n" }
  @stdio.stdout.text.write("\{prefix}==> \{label} <==\n")
  self.last = index
}

///|
async fn run(options : Options) -> Int32 {
  let { sources, follow, writers, retry, .. } = options
  if retry {
    match follow {
      Once =>
        @stdio.stderr.text.write(
          "tail: warning: --retry ignored; --retry is useful only when following\n",
        )
      Descriptor =>
        @stdio.stderr.text.write(
          "tail: warning: --retry only effective for the initial open\n",
        )
      Name => ()
    }
  }
  if follow is Once && !writers.is_empty() {
    @stdio.stderr.text.write(
      "tail: warning: PID ignored; --pid=PID is useful only when following\n",
    )
  }
  if follow is Name {
    if sources.contains("-") {
      raise Failure("cannot follow '-' by name")
    }
    if @async.platform is Windows {
      raise Failure(
        "unsupported capability: comparable Windows file identities",
      )
    }
  }
  if follow is Once && options.count is (Last(0L) | FromStart(@int64.MAX_VALUE)) {
    return 0
  }
  if !(follow is Once) && !writers.is_empty() {
    guard @async.platform is Linux &&
      (@fs.kind("/proc/self") catch { _ => Unknown }) is Directory else {
      raise Failure("--pid requires Linux procfs when following")
    }
  }
  let headers : Headers = { enabled: options.headers, last: -1, }
  let states = Array::make(sources.length(), FollowState::Finished)
  defer (for state in states {
    state.close()
  })
  let mut status = 0
  for index, path in sources {
    if path == "-" {
      headers.select(index, path)
      tail_stream(
        @stdio.stdin,
        options.count,
        options.bytes,
        delimiter=options.delimiter,
      )
      continue
    }
    let file = open_input(path, follow) catch {
      error => {
        let message = open_message(error)
        @stdio.stderr.text.write(
          "tail: cannot open \{@quoting.shell_name(path, force=true)} for reading: \{message}\n",
        )
        status = 1
        if !(follow is Once) && retry {
          states[index] = Waiting(
            missing=error is @os_error.OsError(NotFound, ..),
          )
        }
        continue
      }
    }
    match file {
      Stream(file) => {
        defer file.close()
        headers.select(index, path)
        tail_stream(
          file,
          options.count,
          options.bytes,
          delimiter=options.delimiter,
        )
      }
      Directory => {
        headers.select(index, path)
        @stdio.stderr.text.write(
          "tail: error reading \{@quoting.shell_name(path, force=true)}: Is a directory\n",
        )
        if !(follow is Once) {
          let suffix = if retry { "" } else { "; giving up on this name" }
          @stdio.stderr.text.write(
            "tail: \{@quoting.shell_name(path)}: cannot follow end of this type of file\{suffix}\n",
          )
          if retry {
            states[index] = Waiting(missing=false)
          }
        }
        status = 1
      }
      Regular(file) => {
        defer (if follow is Once { file.handle.close() })
        if !(follow is Once) {
          states[index] = Open(file)
        }
        headers.select(index, path)
        file.offset = tail_file(
          file.handle.size(),
          (len, position) => {
            let data : FixedArray[Byte] = FixedArray::make(len, 0)
            guard file.handle.read_into_at(data.mut_view(), position~) == len else {
              raise Failure("unexpected EOF while reading \{path}")
            }
            data.unsafe_reinterpret_as_bytes()
          },
          options.count,
          options.bytes,
          delimiter=options.delimiter,
        )
      }
    }
  }
  if !(follow is Once) && (status != 0 || states.any(state => state is Open(_))) {
    follow_files(states, options, headers)
  }
  status
}

///|
pub async fn run_main() -> Unit {
  let status = try {
    match parse_arguments(@env.args()[1:]) {
      Help => {
        @stdio.stdout.text.write(metadata_help())
        0
      }
      Version => {
        @stdio.stdout.text.write("tail \{MODULE_VERSION}\n")
        0
      }
      Run(options) => run(options)
    }
  } catch {
    error => {
      @stdio.stderr.text.write("tail: \{open_message(error)}\n")
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
