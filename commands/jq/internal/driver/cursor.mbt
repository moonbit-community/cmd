///|
// Strategy: jq-frame-chunks

///|
priv enum ActiveSource {
  Stdin
  File(@fs.File)
}

///|
/// Open the next operand only when the parser asks for another byte.
priv struct Sources {
  inputs : Array[InputSource]
  stdin : &@io.BinaryReader
  report : async (String) -> Unit
  mut index : Int32
  mut active : ActiveSource?
  mut chunk : BytesView
  mut filename : String?
  mut line : Int32
  mut status : Int32
}

///|
fn Sources::new(
  inputs : Array[InputSource],
  stdin : &@io.BinaryReader,
  report : async (String) -> Unit,
) -> Sources {
  {
    inputs,
    stdin,
    report,
    index: 0,
    active: None,
    chunk: b"",
    filename: None,
    line: 0,
    status: 0,
  }
}

///|
fn Sources::close(self : Sources) -> Unit {
  if self.active is Some(File(file)) {
    file.close()
  }
  self.active = None
}

///|
async fn Sources::next_chunk(self : Sources) -> InputChunk? {
  while self.active is None {
    guard self.inputs.get(self.index) is Some(source) else { return None }
    self.index += 1
    self.line = 0
    match source {
      Stdin => {
        self.filename = Some("<stdin>")
        self.active = Some(Stdin)
      }
      File(path) => {
        self.filename = Some(path)
        let file = @fs.open(path, mode=ReadOnly) catch {
          error => {
            self.status = 2
            let reason = match error {
              @os_error.OsError(NotFound, ..) => "No such file or directory"
              _ => error.to_string()
            }
            (self.report)("jq: error: Could not open file \{path}: \{reason}\n")
            continue
          }
        }
        self.active = Some(File(file))
      }
    }
  }
  if self.chunk.is_empty() {
    let reader : &@io.BinaryReader = match self.active.unwrap() {
      Stdin => self.stdin
      File(file) => file
    }
    guard reader.read() is Some(chunk) else {
      self.close()
      return Some(EndFile)
    }
    self.chunk = chunk[:]
  }
  // Keep source locations at the current line even when the reader prefetched more.
  let available = self.chunk[:self.chunk
    .length()
    .min(STREAM_PARSER_BUFFER_BYTES)]
  let count = match available.find(b"\n") {
    Some(index) => {
      self.line += 1
      index + 1
    }
    None => available.length()
  }
  self.chunk = self.chunk[count:]
  Some(Data(available[:count]))
}

///|
/// Raw input concatenates operands. A log operand ends its own final record.
async fn Sources::read_text(
  self : Sources,
  logs~ : Bool,
  slurp~ : Bool = false,
) -> String? {
  let buffer = @buffer.Buffer()
  while self.next_chunk() is Some(chunk) {
    match chunk {
      EndFile => if logs && buffer.length() > 0 { break }
      Data(bytes) => {
        if !slurp && bytes.has_suffix(b"\n") {
          let line = bytes[:bytes.length() - 1]
          if buffer.length() == 0 {
            return Some(
              if logs {
                @utf8.decode(line)
              } else {
                @utf8.decode_lossy(line)
              },
            )
          }
          buffer.write_bytesview(line)
          break
        }
        buffer.write_bytesview(bytes)
      }
    }
  }
  if buffer.length() == 0 && !slurp {
    return None
  }
  let bytes = buffer.to_bytes()
  Some(if logs { @utf8.decode(bytes) } else { @utf8.decode_lossy(bytes) })
}

///|
priv struct InputCursor {
  sources : Sources
  parser : StreamInput
  options : CliOptions
  mut slurped : Bool
}

///|
fn InputCursor::new(
  options : CliOptions,
  stdin : &@io.BinaryReader,
  report : async (String) -> Unit,
) -> InputCursor {
  let sources = Sources::new(options.inputs, stdin, report)
  {
    sources,
    parser: StreamInput::pull(
      () => sources.next_chunk(),
      sequence=options.sequence,
    ),
    options,
    slurped: false,
  }
}

///|
async fn InputCursor::next(
  self : InputCursor,
  report_sequence_errors~ : Bool = false,
) -> Json? {
  if self.options.slurp {
    if self.slurped {
      return None
    }
    self.slurped = true
    if self.options.raw_input {
      return Some(
        Json::string(self.sources.read_text(logs=false, slurp=true).unwrap()),
      )
    }
    let values : Array[Json] = []
    while self.next_value(report_sequence_errors~) is Some(value) {
      values.push(value)
    }
    return Some(Json::array(values))
  }
  self.next_value(report_sequence_errors~)
}

///|
async fn InputCursor::next_value(
  self : InputCursor,
  report_sequence_errors~ : Bool,
) -> Json? {
  if self.options.raw_input || self.options.logs {
    while self.sources.read_text(logs=self.options.logs) is Some(text) {
      if self.options.raw_input {
        return Some(Json::string(text))
      }
      return Some(
        @json.parse(text, preserve_number_repr=true) catch {
          _ => continue
        },
      )
    }
    return None
  }
  while true {
    try {
      if self.options.stream {
        return self.parser.next_event(errors=self.options.stream_errors)
      }
      return self.parser.next_json()
    } catch {
      SequenceError(message) if report_sequence_errors =>
        (self.sources.report)("jq: ignoring parse error: " + message + "\n")
      error => raise error
    }
  }
  None
}

///|
fn assemble(root : Json, path : ArrayView[Json], value : Json) -> Json {
  match path {
    [] => value
    [String(key), .. rest] => {
      let fields = match root {
        Object(fields) => fields
        _ => Map([])
      }
      fields[key] = assemble(fields.get(key).unwrap_or(null), rest, value)
      Json::object(fields)
    }
    [Number(index, ..), .. rest] => {
      let items = match root {
        Array(items) => items
        _ => []
      }
      let index = index.to_int()
      while items.length() <= index {
        items.push(null)
      }
      items[index] = assemble(items[index], rest, value)
      Json::array(items)
    }
    _ => root
  }
}

///|
#warnings("-78")
async fn InputCursor::request(
  self : InputCursor,
  request : @ast.Request,
) -> Result[Json?, @ast.InterpreterError] {
  match request {
    Input =>
      Ok(self.next()) catch {
        SequenceError(message) => Err(@ast.InputError(message))
        StreamError(message, line, column) =>
          Err(@ast.InputError("\{message} at line \{line}, column \{column}"))
        error => raise error
      }
    InputFilename =>
      Ok(Some(self.sources.filename.map(Json::string).unwrap_or(null)))
    InputLineNumber => Ok(Some(Json(self.sources.line)))
    ModuleMetadata(_) =>
      Err(@ast.EvalError("Module metadata loader is unavailable"))
  }
}
