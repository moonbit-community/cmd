///|
const STREAM_PARSER_BUFFER_BYTES = 4091

///|
priv suberror StreamError {
  StreamError(String, Int32, Int32)
}

///|
priv enum Framing {
  Plain
  AwaitSeparator
  Sequence
}

///|
priv suberror SequenceError {
  SequenceError(String)
}

///|
priv suberror RecordBoundary {
  Separator(String?)
  EndOfInput(String)
}

///|
priv enum InputChunk {
  Data(BytesView)
  EndFile
}

///|
// Retains one input chunk, one scalar token and the current nesting path.
// Container values are never materialized; empty containers are leaf events.
priv struct StreamInput {
  read_chunk : async () -> InputChunk?
  mut chunk : BytesView
  mut position : Int32
  mut line : Int32
  mut column : Int32
  mut buffer_position : Int32
  mut buffer_limit : Int32
  mut utf8_remaining : Int32
  mut buffer_end : Bool
  frames : Array[StreamFrame]
  path : Array[Json]
  ready : Array[Json]
  mut pending : Json?
  mut initialized : Bool
  mut finished : Bool
  mut framing : Framing
  mut previous_space : Bool
}

///|
fn StreamInput::new(reader : &@io.Reader) -> StreamInput {
  StreamInput::pull(() => {
    reader.read_some(max_len=65536).map(bytes => InputChunk::Data(bytes[:]))
  })
}

///|
fn StreamInput::pull(
  read_chunk : async () -> InputChunk?,
  sequence~ : Bool = false,
) -> StreamInput {
  {
    read_chunk,
    chunk: b"",
    position: 0,
    line: 1,
    column: 0,
    buffer_position: 0,
    buffer_limit: STREAM_PARSER_BUFFER_BYTES,
    utf8_remaining: 0,
    buffer_end: false,
    frames: [],
    path: [],
    ready: [],
    pending: None,
    initialized: false,
    finished: false,
    framing: if sequence {
      AwaitSeparator
    } else {
      Plain
    },
    previous_space: false,
  }
}

///|
async fn StreamInput::peek(self : StreamInput) -> Byte? {
  while self.position == self.chunk.length() {
    match (self.read_chunk)() {
      None => return None
      Some(Data(bytes)) => {
        self.chunk = bytes
        self.position = 0
      }
      Some(EndFile) => {
        self.buffer_position = 0
        self.buffer_limit = STREAM_PARSER_BUFFER_BYTES
        self.utf8_remaining = 0
        self.buffer_end = true
      }
    }
  }
  Some(self.chunk[self.position])
}

///|
async fn StreamInput::take(self : StreamInput) -> Byte? {
  guard self.peek() is Some(byte) else { return None }
  self.consume(byte)
  Some(byte)
}

///|
fn StreamInput::consume(self : StreamInput, byte : Byte) -> Unit {
  self.previous_space = json_space(byte)
  self.position += 1
  self.advance_buffer(byte)
  if byte == b'\n' {
    self.line += 1
    self.column = 0
  } else {
    self.column += 1
  }
}

///|
fn StreamInput::advance_buffer(self : StreamInput, byte : Byte) -> Unit {
  self.buffer_position += 1
  if self.buffer_position <= STREAM_PARSER_BUFFER_BYTES {
    self.utf8_remaining = if byte >= b'\x80' && byte <= b'\xbf' {
      (self.utf8_remaining - 1).max(0)
    } else if byte >= b'\xc2' && byte <= b'\xdf' {
      1
    } else if byte >= b'\xe0' && byte <= b'\xef' {
      2
    } else if byte >= b'\xf0' && byte <= b'\xf4' {
      3
    } else {
      0
    }
    if self.buffer_position == STREAM_PARSER_BUFFER_BYTES {
      self.buffer_limit += self.utf8_remaining
    }
  }
  self.buffer_end = (
      byte == b'\n' && self.buffer_position <= STREAM_PARSER_BUFFER_BYTES
    ) ||
    self.buffer_position == self.buffer_limit
  if self.buffer_end {
    self.buffer_position = 0
    self.buffer_limit = STREAM_PARSER_BUFFER_BYTES
    self.utf8_remaining = 0
  }
}

///|
async fn StreamInput::discard_buffer(self : StreamInput) -> Unit {
  // The fixed jq CLI feeds fgets-sized, newline-terminated parser buffers.
  // Recovery drops the remainder without advancing the parser's location.
  while !self.buffer_end && self.peek() is Some(byte) {
    if self.buffer_end {
      break
    }
    self.position += 1
    self.advance_buffer(byte)
  }
}

///|
async fn StreamInput::space(self : StreamInput) -> Byte? {
  while self.peek() is Some(byte) {
    if !json_space(byte) {
      return Some(byte)
    }
    self.consume(byte)
  }
  None
}

///|
fn[T] StreamInput::error(
  self : StreamInput,
  message : String,
  next~ : Bool = false,
) -> T raise StreamError {
  raise StreamError(
    message,
    self.line,
    self.column + (if next { 1 } else { 0 }),
  )
}

///|
// Borrow a contiguous token directly. Only a token crossing a refill needs storage.
async fn StreamInput::token(
  self : StreamInput,
  quoted : Bool,
  streaming : Bool,
) -> BytesView {
  let mut partial : @buffer.Buffer? = None
  let mut escaped = false
  let mut start = self.position
  if quoted {
    self.consume(b'"')
  }
  for ;; {
    let mut closed = false
    while self.position < self.chunk.length() {
      let byte = self.chunk[self.position]
      if self.framing is Sequence && byte == b'\x1e' {
        break
      }
      if !quoted &&
        (
          json_space(byte) ||
          byte is (b'[' | b']' | b'{' | b'}' | b':' | b',' | b'"')
        ) {
        break
      }
      self.consume(byte)
      if quoted {
        if escaped {
          escaped = false
        } else if byte == b'\\' {
          escaped = true
        } else if byte == b'"' {
          closed = true
          break
        }
      }
    }
    let bytes = self.chunk[start:self.position]
    if closed || self.position < self.chunk.length() {
      let token = match partial {
        None => bytes
        Some(buffer) => {
          buffer.write_bytesview(bytes)
          buffer.to_bytes()[:]
        }
      }
      if quoted && !closed {
        self.consume(b'\x1e')
        raise self.truncated_string(token[1:], streaming)
      }
      return token
    }
    let buffer = match partial {
      Some(buffer) => buffer
      None => @buffer.Buffer()
    }
    buffer.write_bytesview(bytes)
    if self.peek() is None {
      if !quoted {
        return buffer.to_bytes()[:]
      }
      if self.framing is Sequence {
        raise EndOfInput("Unfinished string at EOF")
      }
      self.error("Unfinished string at EOF")
    }
    partial = Some(buffer)
    start = self.position
  }
}

///|
fn StreamInput::truncated_string(
  self : StreamInput,
  bytes : BytesView,
  streaming : Bool,
) -> RecordBoundary {
  if !self.frames.is_empty() {
    return Separator(Some("Truncated value"))
  }
  let text = @utf8.decode_lossy(bytes)
  if text.is_empty() {
    return Separator(None)
  }
  let numeric = @ast.parse_number(text) is Some(_)
  if !streaming {
    return Separator(
      Some(
        if numeric {
          "Potentially truncated top-level numeric value"
        } else {
          "Truncated value"
        },
      ),
    )
  }
  if numeric || text is ("true" | "false" | "null") {
    Separator(None)
  } else {
    Separator(Some(literal_error(text)))
  }
}

///|
async fn StreamInput::scalar(
  self : StreamInput,
  quoted : Bool,
  streaming : Bool,
) -> Json {
  let token = self.token(quoted, streaming)
  if quoted {
    @json.parse(@utf8.decode_lossy(token)) catch {
      _ => self.error("Invalid escape")
    }
  } else {
    let text = @utf8.decode_lossy(token)
    let value = match text {
      "true" => Some(Json::boolean(true))
      "false" => Some(Json::boolean(false))
      "null" => Some(Json::null())
      _ => @ast.parse_number(text)
    }
    let next = self.peek()
    if self.framing is Sequence {
      let top_number = self.frames.is_empty() &&
        value is Some(_) &&
        !(text is ("true" | "false" | "null"))
      if next == Some(b'\x1e') {
        if !streaming || !self.frames.is_empty() {
          ignore(self.take())
          raise Separator(
            Some(
              if top_number {
                "Potentially truncated top-level numeric value"
              } else {
                "Truncated value"
              },
            ),
          )
        }
        if value is None {
          ignore(self.take())
          raise Separator(Some(literal_error(text)))
        }
      } else if next is None {
        if value is None {
          raise EndOfInput(literal_error(text) + " at EOF")
        }
        if !streaming && top_number {
          raise EndOfInput(
            "Potentially truncated top-level numeric value at EOF",
          )
        }
      }
    }
    match value {
      Some(value) => value
      None => {
        let message = literal_error(text)
        if next == Some(b'\n') {
          raise StreamError(message, self.line + 1, 0)
        }
        self.error(message, next=next is Some(_))
      }
    }
  }
}

///|
fn literal_error(text : String) -> String {
  if text.has_prefix("'") {
    "Invalid string literal; expected \", but got '"
  } else if text.has_prefix("t") ||
    text.has_prefix("f") ||
    text.has_prefix("nu") {
    "Invalid literal"
  } else {
    "Invalid numeric literal"
  }
}

///|
fn unmatched_end(byte : Byte, streaming : Bool) -> String {
  let message = if byte == b']' { "Unmatched ']'" } else { "Unmatched '}'" }
  if streaming {
    message + " at the top-level"
  } else {
    message
  }
}

///|
fn StreamInput::reset_record(self : StreamInput) -> Unit {
  self.pending = None
  self.frames.clear()
  self.path.clear()
  self.ready.clear()
}

///|
fn StreamInput::sequence_error(
  self : StreamInput,
  message : String,
  errors~ : Bool,
  resync~ : Bool = false,
) -> Json? raise SequenceError {
  let detail = message +
    " at line " +
    self.line.to_string() +
    ", column " +
    self.column.to_string() +
    (if resync { " (need RS to resync)" } else { "" })
  let path = if errors { [..self.path] } else { [] }
  self.reset_record()
  if errors {
    Some(Json::array([Json::string(detail), Json::array(path)]))
  } else {
    raise SequenceError(detail)
  }
}

///|
priv enum StreamPhase {
  First
  Next
  Colon
  Value
  Done
}

///|
priv struct StreamFrame {
  object : Bool
  mut phase : StreamPhase
  mut index : Int32
}

///|
async fn StreamInput::next_event(
  self : StreamInput,
  errors~ : Bool = false,
  streaming~ : Bool = true,
  open_container~ : ((ArrayView[Json], Bool) -> Unit)? = None,
) -> Json? {
  if !self.ready.is_empty() {
    return Some(self.ready.remove(0))
  }
  if self.finished {
    return None
  }
  if !self.initialized && self.peek() == Some(b'\xef') {
    ignore(self.take())
    guard self.take() == Some(b'\xbb') && self.take() == Some(b'\xbf') else {
      self.error("Malformed BOM")
    }
    self.column = 0
  }
  self.initialized = true
  if self.framing is AwaitSeparator {
    while self.take() is Some(byte) {
      if byte == b'\x1e' {
        self.framing = Sequence
        break
      }
    }
    if self.framing is AwaitSeparator {
      self.finished = true
      return self.sequence_error("Unfinished abandoned text at EOF", errors~)
    }
  }
  let frames = self.frames
  let path = self.path
  while self.space() is Some(byte) {
    let current = frames.last()
    let failure = try {
      match byte {
        b'\x1e' if self.framing is Sequence => {
          let truncated = !frames.is_empty() &&
            (streaming || !self.previous_space)
          ignore(self.take())
          if truncated {
            raise Separator(Some("Truncated value"))
          }
          self.reset_record()
        }
        b'[' | b'{' => {
          ignore(self.take())
          if current is Some(frame) {
            guard (!frame.object && frame.phase is (First | Next)) ||
              (frame.object && frame.phase is Value) else {
              self.error("Expected a separator between values")
            }
            frame.phase = Done
          }
          let object = byte == b'{'
          if open_container is Some(open) {
            open(path[:], object)
          }
          frames.push({ object, phase: First, index: 0, })
          path.push(if object { Json::null() } else { Json(0) })
        }
        b':' => {
          ignore(self.take())
          guard current is Some(frame) && frame.object && frame.phase is Colon else {
            self.error("':' not as part of an object")
          }
          guard self.pending is Some(String(_) as key) else {
            self.error("Object keys must be strings")
          }
          path[path.length() - 1] = key
          self.pending = None
          frame.phase = Value
        }
        b',' => {
          ignore(self.take())
          guard current is Some(frame) && frame.phase is Done else {
            self.error("Expected value before ','")
          }
          if self.pending is Some(value) {
            self.ready.push(Json::array([Json::array([..path]), value]))
            self.pending = None
          }
          frame.index += 1
          frame.phase = Next
          path[path.length() - 1] = if frame.object {
            Json::null()
          } else {
            Json(frame.index)
          }
        }
        b']' | b'}' => {
          ignore(self.take())
          guard current is Some(frame) else {
            self.error(unmatched_end(byte, streaming))
          }
          if frame.phase is Next {
            self.error(
              if frame.object {
                "Expected another key:value pair"
              } else {
                "Expected another array element"
              },
            )
          }
          guard frame.object == (byte == b'}') else {
            self.error("Unmatched container delimiter")
          }
          if frame.object && frame.phase is Colon {
            self.error("Objects must consist of key:value pairs")
          }
          guard frame.phase is (First | Done) else {
            self.error("Missing value in key:value pair")
          }
          let empty = frame.phase is First
          if self.pending is Some(value) {
            self.ready.push(Json::array([Json::array([..path]), value]))
            self.pending = None
          }
          if !empty {
            self.ready.push(Json::array([Json::array([..path])]))
          }
          ignore(frames.pop())
          ignore(path.pop())
          if empty {
            self.ready.push(
              Json::array([
                Json::array([..path]),
                if frame.object {
                  Json::object(Map([]))
                } else {
                  Json::array([])
                },
              ]),
            )
          }
        }
        _ => {
          let value = self.scalar(byte == b'"', streaming)
          match current {
            None => {
              if byte != b'"' &&
                self.peek() is Some(delimiter) &&
                [b']', b'}', b':', b','].contains(delimiter) {
                self.error(
                  match delimiter {
                    b']' | b'}' => unmatched_end(delimiter, streaming)
                    b':' => "':' not as part of an object"
                    _ => "Expected value before ','"
                  },
                  next=true,
                )
              }
              self.ready.push(Json::array([Json::array([]), value]))
            }
            Some(frame) =>
              if frame.object && frame.phase is (First | Next) {
                self.pending = Some(value)
                frame.phase = Colon
              } else {
                guard (!frame.object && frame.phase is (First | Next)) ||
                  (frame.object && frame.phase is Value) else {
                  self.error("Expected separator between values", next=true)
                }
                self.pending = Some(value)
                frame.phase = Done
              }
          }
        }
      }
      None
    } catch {
      Separator(None) => {
        self.reset_record()
        continue
      }
      Separator(Some(message)) => return self.sequence_error(message, errors~)
      EndOfInput(message) => {
        self.finished = true
        return self.sequence_error(message, errors~)
      }
      StreamError(_, _, _) as error => Some(error)
      error => raise error
    }
    if failure is Some(StreamError(message, line, column) as error) {
      if line > self.line || (line == self.line && column > self.column) {
        ignore(self.take())
      }
      self.line = line
      self.column = column
      if self.framing is Sequence {
        return self.sequence_error(message, errors~, resync=true)
      }
      self.ready.push(
        Json::array([
          Json::string(
            message +
            " at line " +
            line.to_string() +
            ", column " +
            column.to_string(),
          ),
          Json::array([..path]),
        ]),
      )
      self.pending = None
      frames.clear()
      path.clear()
      self.discard_buffer()
      if !errors {
        self.ready.clear()
        raise error
      }
    }
    if !self.ready.is_empty() {
      return Some(self.ready.remove(0))
    }
  }
  self.finished = true
  if !frames.is_empty() {
    if self.framing is Sequence {
      return self.sequence_error("Unfinished JSON term at EOF", errors~)
    }
    if errors {
      self.ready.push(
        Json::array([
          Json::string(
            "Unfinished JSON term at EOF at line " +
            self.line.to_string() +
            ", column " +
            self.column.to_string(),
          ),
          Json::array([..path]),
        ]),
      )
    } else {
      self.error("Unfinished JSON term at EOF")
    }
  }
  if self.ready.is_empty() {
    None
  } else {
    Some(self.ready.remove(0))
  }
}
