///|
pub(all) enum Encoding {
  Utf8
  Bytewise
}

///|
pub fn Encoding::argument(self : Encoding, value : String) -> String {
  match self {
    Utf8 => value
    Bytewise => @bytere.argument(value)
  }
}

///|
pub fn Encoding::path(self : Encoding, value : String) -> String raise {
  match self {
    Utf8 => value
    Bytewise => @utf8.decode(@bytere.bytes(value), ignore_bom=false)
  }
}

///|
pub fn Encoding::decode(self : Encoding, bytes : BytesView) -> String raise {
  match self {
    Utf8 =>
      @utf8.decode(bytes, ignore_bom=false) catch {
        _ => raise Failure("invalid UTF-8 input")
      }
    Bytewise => @bytere.text(bytes)
  }
}

///|
fn Encoding::encode(self : Encoding, value : String) -> Bytes {
  match self {
    Utf8 => @utf8.encode(value)
    Bytewise => @bytere.bytes(value)
  }
}

///|
priv enum Source {
  File(@fs.File)
  Memory(Bytes)
}

///|
priv struct Reader {
  source : Source
  mut offset : Int32
  mut carry : Bytes
}

///|
fn Reader::new(source : Source) -> Reader {
  { source, offset: 0, carry: b"", }
}

///|
fn Reader::close(self : Reader) -> Unit {
  if self.source is File(file) {
    file.close()
  }
}

///|
const BLOCK_SIZE : Int32 = 16384

///|
fn Reader::read(self : Reader) -> BytesView raise {
  match self.source {
    File(file) => {
      let block = FixedArray::make(BLOCK_SIZE, b'\x00')
      let count = file.read_into(block.mut_view())
      block.unsafe_reinterpret_as_bytes()[:count]
    }
    Memory(data) => {
      let start = self.offset
      self.offset += BLOCK_SIZE.min(data.length() - start)
      data[start:self.offset]
    }
  }
}

///|
fn Reader::next(self : Reader, encoding : Encoding) -> String? raise {
  let bytes = self.read()
  if bytes.is_empty() {
    guard self.carry.is_empty() else { raise Failure("invalid UTF-8 input") }
    return None
  }
  if encoding is Bytewise {
    return Some(@bytere.text(bytes))
  }
  let data = if self.carry.is_empty() {
    bytes
  } else {
    let buffer = @buffer.Buffer(capacity=self.carry.length() + bytes.length())
    buffer.write_bytesview(self.carry)
    buffer.write_bytesview(bytes)
    buffer.to_bytes()[:]
  }
  let mut start = data.length() - 1
  while start > 0 && (data[start].to_int() & 0xc0) == 0x80 {
    start -= 1
  }
  let head = data[start].to_int()
  let width = if head >= 0xf0 && head <= 0xf4 {
    4
  } else if head >= 0xe0 && head <= 0xef {
    3
  } else if head >= 0xc2 && head <= 0xdf {
    2
  } else {
    1
  }
  let end = if data.length() - start < width { start } else { data.length() }
  self.carry = data[end:].to_owned()
  if end == 0 {
    return self.next(encoding)
  }
  Some(encoding.decode(data[:end]))
}

///|
pub fn is_stdin(path : String) -> Bool {
  path is ("-" | "/dev/stdin")
}

///|
priv enum OutputEvent {
  Stdout(String)
  Stderr(String)
}

///|
pub(all) struct Sandbox {
  inputs : Set[String]
  location : String
}

///|
pub struct Host {
  encoding : Encoding
  priv sandbox : Sandbox?
  priv mut stdin : Reader?
  priv mut current : Reader?
  priv readers : Map[String, Reader]
  priv writers : Map[String, @fs.File]
  priv events : Array[OutputEvent]
  priv mut fatal : String?
}

///|
pub fn Host::new(encoding~ : Encoding = Utf8, sandbox? : Sandbox) -> Host {
  {
    sandbox,
    encoding,
    stdin: None,
    current: None,
    readers: Map([]),
    writers: Map([]),
    events: [],
    fatal: None,
  }
}

///|
pub fn Host::stage_stdin(self : Host, bytes : Bytes) -> Unit {
  self.stdin = Some(Reader::new(Memory(bytes)))
}

///|
pub fn Host::input_path(self : Host, name : String) -> String raise {
  let path = self.encoding.path(name)
  if self.sandbox is Some(policy) && !policy.inputs.contains(name) {
    let message = policy.location +
      "fatal: cannot add a new file (\{path}) to ARGV in sandbox mode"
    self.fatal = Some(message)
    raise Failure(message)
  }
  path
}

///|
fn Host::open(self : Host, name : String) -> Reader raise {
  let path = if name == "-" { name } else { self.input_path(name) }
  if is_stdin(path) {
    guard self.stdin is Some(reader) else {
      raise Failure("standard input is unavailable during this operation")
    }
    reader
  } else {
    Reader::new(File(@fs.open(path, mode=ReadOnly)))
  }
}

///|
pub fn Host::input(self : Host, request : @awk.InputRequest) -> @awk.InputReply {
  match request {
    Open(name) => {
      self.current = Some(
        self.open(name) catch {
          err => return Failed(name + ": " + self.diagnostic(err))
        },
      )
      Ready
    }
    Read =>
      match
        (self.current.unwrap().next(self.encoding) catch {
          err => return Failed(self.diagnostic(err))
        }) {
        Some(text) => Chunk(text)
        None => End
      }
    Close => {
      if self.current is Some(reader) {
        reader.close()
      }
      self.current = None
      Ready
    }
  }
}

///|
pub fn Host::output(self : Host, text : String) -> String? {
  self.events.push(Stdout(text))
  None
}

///|
pub async fn Host::flush(self : Host) -> Unit {
  if self.events.is_empty() {
    return
  }
  defer self.events.clear()
  for event in self.events {
    let (stream, text) = match event {
      Stdout(text) => (@stdio.stdout, text)
      Stderr(text) => (@stdio.stderr, text)
    }
    stream.write(self.encoding.encode(text))
  }
}

///|
pub fn Host::diagnostic(self : Host, error : Error) -> String {
  self.fatal.unwrap_or(
    match error {
      @awk.Invalid(message) | @awk.InputFailure(message) | Failure(message) =>
        message
      _ => error.to_string()
    },
  )
}

///|
pub fn Host::io(self : Host, request : @awk.IORequest) -> @awk.IOReply {
  if self.sandbox is Some(policy) {
    match request {
      Execute(_) => {
        self.fatal = Some(
          policy.location +
          "fatal: 'system' function not allowed in sandbox mode",
        )
        return IOEnd
      }
      OpenReader(_, _) | OpenWriter(_, _) | WriteWriter(_, _) => {
        self.fatal = Some(
          policy.location + "fatal: redirection not allowed in sandbox mode",
        )
        return IOEnd
      }
      _ => ()
    }
  }
  match request {
    OpenReader(_, true) | OpenWriter(_, "|") | Execute(_) => {
      self.fatal = Some(
        "process pipes and system() are unavailable in this awk profile",
      )
      IOEnd
    }
    OpenReader(name, false) => {
      self.readers[name] = self.open(name) catch {
        err => return IOFailed(name + ": " + self.diagnostic(err))
      }
      IOReady
    }
    ReadReader(name) =>
      match
        (self.readers[name].next(self.encoding) catch {
          err => return IOFailed(self.diagnostic(err))
        }) {
        Some(text) => IOData(text)
        None => IOEnd
      }
    OpenWriter(name, mode) => {
      self.writers[name] = @fs.open(
        self.encoding.path(name),
        mode=WriteOnly,
        create_mode=if mode == ">>" { OpenOrCreate } else { CreateOrTruncate },
        append=mode == ">>",
      ) catch {
        err => return IOFailed(name + ": " + self.diagnostic(err))
      }
      IOReady
    }
    WriteWriter("/dev/stderr", text) => {
      self.events.push(Stderr(text))
      IOReady
    }
    WriteWriter(name, text) => {
      self.writers[name].write(self.encoding.encode(text)) catch {
        err => return IOFailed(name + ": " + self.diagnostic(err))
      }
      IOReady
    }
    CloseStream(name) => {
      if self.readers.get(name) is Some(reader) {
        reader.close()
        self.readers.remove(name)
      }
      if self.writers.get(name) is Some(file) {
        file.close()
        self.writers.remove(name)
      }
      IOStatus(0)
    }
    FlushStream(name) =>
      IOStatus(
        if name == "" ||
          name == "-" ||
          name == "/dev/stdout" ||
          name == "/dev/stderr" ||
          self.writers.contains(name) {
          0
        } else {
          -1
        },
      )
  }
}
