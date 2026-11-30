///|
priv suberror CliError {
  CliError(String)
}

///|
priv enum CountSpec {
  First(Int64)
  AllButLast(Int64)
}

///|
const CHUNK_SIZE : Int32 = 65536

///|
priv struct HeadOutput {
  writer : &@io.BinaryWriter
  mut failed : Bool
}

///|
impl @io.BinaryWriter for HeadOutput

///|
impl @io.BinaryWriterImpl for HeadOutput with fn name(_) {
  "HeadOutput"
}

///|
impl @io.BinaryWriterImpl for HeadOutput with fn get_controller(self) {
  @io.BinaryWriterImpl::get_controller(self.writer)
}

///|
impl @io.BinaryWriterImpl for HeadOutput with fn flush_partial_data(self) {
  self.writer.flush_partial_data()
}

///|
impl @io.BinaryWriterImpl for HeadOutput with fn raw_write_impl(
  self,
  data,
  offset~,
  len~,
) {
  errdefer {
    self.failed = true
  }
  self.writer.write(data[offset:offset + len])
  len
}

///|
fn scaled_count(
  number : Int64,
  suffix : String,
  original : String,
) -> Int64 raise CliError {
  if suffix == "b" {
    if number > 9223372036854775807L / 512L {
      raise CliError("head: invalid count: '\{original}'")
    }
    return number * 512L
  }
  let (base, power) = match suffix {
    "" => return number
    "kB" | "KB" => (1000L, 1)
    "K" | "KiB" => (1024L, 1)
    "MB" => (1000L, 2)
    "M" | "MiB" => (1024L, 2)
    "GB" => (1000L, 3)
    "G" | "GiB" => (1024L, 3)
    "TB" => (1000L, 4)
    "T" | "TiB" => (1024L, 4)
    "PB" => (1000L, 5)
    "P" | "PiB" => (1024L, 5)
    "EB" => (1000L, 6)
    "E" | "EiB" => (1024L, 6)
    "ZB" => (1000L, 7)
    "Z" | "ZiB" => (1024L, 7)
    "YB" => (1000L, 8)
    "Y" | "YiB" => (1024L, 8)
    "RB" => (1000L, 9)
    "R" | "RiB" => (1024L, 9)
    "QB" => (1000L, 10)
    "Q" | "QiB" => (1024L, 10)
    _ => raise CliError("head: invalid count: '\{original}'")
  }
  let mut result = number
  for _ in 0..<power {
    if result > 9223372036854775807L / base {
      raise CliError("head: invalid count: '\{original}'")
    }
    result *= base
  }
  result
}

///|
fn parse_count(text : String) -> CountSpec raise CliError {
  let (exclude_tail, unsigned) = if text is ['+', .. rest] {
    (false, rest.to_owned())
  } else if text is ['-', .. rest] {
    (true, rest.to_owned())
  } else {
    (false, text)
  }
  let mut split = 0
  while split < unsigned.length() && unsigned[split] is ('0'..<='9') {
    split += 1
  }
  if split == 0 {
    raise CliError("head: invalid count: '\{text}'")
  }
  let number = @string.parse_int64(unsigned[0:split]) catch {
    _ => raise CliError("head: invalid count: '\{text}'")
  }
  let count = scaled_count(number, unsigned[split:].to_owned(), text)
  if exclude_tail {
    AllButLast(count)
  } else {
    First(count)
  }
}

///|
fn obsolete_count_arg(arg : String) -> Array[String]? {
  if arg.length() < 2 || !(arg[0] is '-') {
    return None
  }
  let body = arg[1:]
  let mut split = 0
  while split < body.length() && body[split] is ('0'..<='9') {
    split += 1
  }
  if split == 0 {
    return None
  }
  let mut bytes_mode = false
  let mut lines_mode = false
  let mut scale = ""
  let flags : Array[String] = []
  for modifier in body[split:] {
    match modifier {
      'b' => {
        bytes_mode = true
        scale = "b"
      }
      'k' => {
        bytes_mode = true
        scale = "K"
      }
      'm' => {
        bytes_mode = true
        scale = "M"
      }
      'c' => bytes_mode = true
      'l' => lines_mode = true
      'q' => flags.push("-q")
      'v' => flags.push("-v")
      _ => return None
    }
  }
  if bytes_mode && lines_mode {
    return None
  }
  let normalized : Array[String] = [if bytes_mode { "-c" } else { "-n" }]
  normalized.push(body[0:split].to_owned() + scale)
  normalized.append(flags)
  Some(normalized)
}

///|
fn legacy_count_args(args : ArrayView[String]) -> Array[String] {
  let normalized : Array[String] = []
  if !args.is_empty() && obsolete_count_arg(args[0]) is Some(legacy) {
    normalized.append(legacy)
    for arg in args[1:] {
      normalized.push(arg)
    }
    return normalized
  }
  for arg in args {
    normalized.push(arg)
  }
  normalized
}

///|
// Reading at most R bytes when R records remain leaves the shared descriptor
// at the first unprinted byte, even when every remaining byte is a delimiter.
async fn first_records_exact(
  reader : &@io.BinaryReader,
  writer : &@io.BinaryWriter,
  count : Int64,
  delimiter : Byte,
) -> Unit {
  guard count > 0 else { return }
  let buffer = FixedArray::make(
    count.min(CHUNK_SIZE.to_int64()).to_int(),
    b'\x00',
  )
  let pending = @buffer.Buffer()
  let mut remaining = count
  while remaining > 0 {
    let size = remaining.min(buffer.length().to_int64()).to_int()
    let n = reader.read_into(buffer.mut_view(end=size))
    if n == 0 {
      @stream.flush_binary(writer, pending)
      break
    }
    let bytes = buffer.unsafe_reinterpret_as_bytes()[:n]
    let mut end = 0
    for index in 0..<n {
      if bytes[index] == delimiter {
        remaining -= 1
        end = index + 1
      }
    }
    if end > 0 {
      @stream.flush_binary(writer, pending)
      writer.write(bytes[:end])
    }
    pending.write_bytesview(bytes[end:])
  }
}

///|
async fn head_reader(
  reader : &@io.BinaryReader,
  writer : &@io.BinaryWriter,
  spec : CountSpec,
  bytes_mode : Bool,
  delimiter : Byte,
  preserve_offset~ : Bool = false,
) -> Unit {
  let separator = Bytes::from_array([delimiter])
  match (bytes_mode, spec) {
    (false, First(count)) if preserve_offset =>
      first_records_exact(reader, writer, count, delimiter)
    (false, First(count)) =>
      for left = count; left > 0; left = left - 1 {
        guard reader.read_until(separator, include_delimiter=true)
          is Some(record) else {
          break
        }
        writer.write(record)
      }
    (false, AllButLast(count)) => {
      let records = @deque.Deque([])
      while reader.read_until(separator, include_delimiter=true) is Some(record) {
        records.push_back(record)
        if records.length().to_int64() > count {
          writer.write(records.pop_front().unwrap())
        }
      }
    }
    (true, First(count)) => {
      guard count > 0 else { return }
      let buffer = FixedArray::make(
        count.min(CHUNK_SIZE.to_int64()).to_int(),
        b'\x00',
      )
      let mut remaining = count
      while remaining > 0 {
        let limit = remaining.min(buffer.length().to_int64()).to_int()
        let n = reader.read_into(buffer.mut_view(end=limit))
        guard n > 0 else { break }
        writer.write(buffer.unsafe_reinterpret_as_bytes()[:n])
        remaining -= n.to_int64()
      }
    }
    (true, AllButLast(count)) => {
      let pending : @deque.Deque[BytesView] = @deque.Deque([])
      let mut held = 0L
      while reader.read() is Some(chunk) {
        pending.push_back(chunk[:])
        held += chunk.length().to_int64()
        while held > count {
          let first = pending.pop_front().unwrap()
          let n = (held - count).min(first.length().to_int64()).to_int()
          writer.write(first[:n])
          if n < first.length() {
            pending.push_front(first[n:])
          }
          held -= n.to_int64()
        }
      }
    }
  }
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args.length() == 1 && metadata_args[0] == "--version" {
    @stdio.stdout.text.write("head \{MODULE_VERSION}\n")
    return
  }
  let args = legacy_count_args(@env.args()[1:])
  let parsed = @cli.parse(args, option_specs()) catch {
    @cli.CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("head: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let (spec, bytes_mode) = try {
    match parsed.last_occurrence(["lines", "bytes"]) {
      Some("bytes") => (parse_count(parsed.last_value("bytes").unwrap()), true)
      Some(_) => (parse_count(parsed.last_value("lines").unwrap()), false)
      None => (First(DEFAULT_LINES.to_int64()), false)
    }
  } catch {
    CliError(message) => {
      @stdio.stderr.text.write(message + "\n")
      @env.exit(1)
      return
    }
  }
  let sources = if parsed.operands.is_empty() { ["-"] } else { parsed.operands }
  let header_mode = parsed.last_occurrence(["quiet", "verbose"])
  let show_headers = header_mode == Some("verbose") ||
    (sources.length() > 1 && header_mode != Some("quiet"))
  let delimiter : Byte = if parsed.contains("zero-terminated") {
    b'\x00'
  } else {
    b'\n'
  }
  let mut failed = false
  let sink : HeadOutput = { writer: @stdio.stdout, failed: false, }
  let output = @io.BufferedWriter(sink, size=CHUNK_SIZE)
  for index, path in sources {
    try {
      if show_headers {
        let name = if path == "-" { "standard input" } else { path }
        let prefix = if index > 0 { "\n" } else { "" }
        @io.Utf8Writer(output).write("\{prefix}==> \{name} <==\n")
      }
      if path == "-" {
        let preserve_offset = !bytes_mode &&
          spec is First(_) &&
          (@terminal.descriptor_kind(0) catch { _ => Regular }) is Regular
        head_reader(
          @stdio.stdin,
          output,
          spec,
          bytes_mode,
          delimiter,
          preserve_offset~,
        )
      } else {
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        head_reader(file, output, spec, bytes_mode, delimiter)
      }
      output.flush()
    } catch {
      err => {
        if !sink.failed {
          output.flush() catch {
            write_error => {
              @stdio.stderr.text.write(
                "head: \{@stream.transport_cause(write_error)}\n",
              )
              @env.exit(1)
              return
            }
          }
        }
        @stdio.stderr.text.write("head: \{@stream.transport_cause(err)}\n")
        failed = true
        if sink.failed {
          break
        }
      }
    }
  }
  if failed {
    @env.exit(1)
  }
}
