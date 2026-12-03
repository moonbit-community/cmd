///|
let command : @argparse.Command = @argparse.Command(
  "rev",
  flags=command_flags(),
  positionals=[
    @argparse.PositionArg("operands", num_args=@argparse.ValueRange()),
  ],
  disable_help_flag=true,
  disable_version_flag=true,
  disable_help_subcommand=true,
)

///|
priv suberror InvalidCRecord {
  InvalidCRecord
}

///|
priv struct RevOutput {
  writer : &@io.BinaryWriter
  buffer : FixedArray[Byte]
  delimiter : Byte
  mut length : Int32
  mut pending : (BytesView, Bool, Int32)?
  count : Ref[Int64]
  mut failed : Bool
}

///|
async fn RevOutput::flush(self : RevOutput) -> Unit {
  let length = self.length
  self.length = 0
  errdefer {
    self.failed = true
  }
  if length > 0 {
    self.writer.write(self.buffer.unsafe_reinterpret_as_bytes()[:length])
  }
}

///|
// Copy backwards into a fixed output buffer. Suspend only at a full buffer;
// count a record after its terminator is buffered, exactly as BufferedWriter.
fn RevOutput::append(
  self : RevOutput,
  data : BytesView,
  terminated : Bool,
  remaining : Int32,
) -> Bool {
  let copied = remaining.min(self.buffer.length() - self.length)
  let mut index = 0
  // A big-endian store reverses the eight bytes of a little-endian load.
  // Both accesses stay within this record view and the free output span.
  while copied - index >= 8 {
    self.buffer.unsafe_write_uint64_be(
      self.length + index,
      data.unsafe_read_uint64_le(remaining - index - 8),
    )
    index += 8
  }
  while index < copied {
    self.buffer[self.length + index] = data[remaining - index - 1]
    index += 1
  }
  self.length += copied
  let remaining = remaining - copied
  if remaining > 0 || (terminated && self.length == self.buffer.length()) {
    self.pending = Some((data, terminated, remaining))
    return false
  }
  if terminated {
    self.buffer[self.length] = self.delimiter
    self.length += 1
  }
  self.count.val += 1L
  self.pending = None
  true
}

///|
fn contains_non_ascii(data : BytesView) -> Bool {
  let mut index = 0
  while data.length() - index >= 8 {
    if (data.unsafe_read_uint64_le(index) & 0x8080808080808080UL) != 0UL {
      return true
    }
    index += 8
  }
  while index < data.length() {
    if data[index].to_int() >= 128 {
      return true
    }
    index += 1
  }
  false
}

///|
pub async fn run_main() -> Unit {
  let parsed = command.parse(argv=@env.args()[1:], env=Map([])) catch {
    error => {
      let text = error.to_string()
      let line = match text.rev_find("' found") {
        Some(end) => text[:end + 7]
        None => text.split("\n").next().unwrap_or(text[:])
      }
      let (message, option) = match line {
        [.. "error: unexpected argument '--", .. rest] => {
          let spelling = rest.strip_suffix("' found").unwrap_or(rest)
          let name = spelling.split("=").next().unwrap_or(spelling).to_owned()
          let message = if spelling.contains("=") &&
            ["help", "version", "zero"].contains(name) {
            "flag does not accept a value"
          } else {
            "unknown option"
          }
          (message, name)
        }
        [.. "error: unexpected argument '-", .. rest] =>
          (
            "unknown short option",
            rest.strip_suffix("' found").unwrap_or(rest).to_owned(),
          )
        _ => (text, "")
      }
      @stdio.stderr.text.write("rev: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  let operands = parsed.values.get("operands").unwrap_or([])
  if parsed.flags.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.flags.contains("version") {
    @stdio.stdout.text.write("rev \{MODULE_VERSION}\n")
    return
  }
  let delimiter = if parsed.flags.contains("zero") { b'\x00' } else { b'\n' }
  let profile = @textwidth.current()
  if operands.is_empty() {
    let lines = Ref(0L)
    reverse_reader(@stdio.stdin, lines, delimiter~, profile~) catch {
      error => {
        @stdio.stderr.text.write(
          "rev: stdin: " +
          lines.val.to_string() +
          ": " +
          error_message(error) +
          "\n",
        )
        @env.exit(1)
      }
    }
    return
  }
  let mut status = 0
  for path in operands {
    let mut opened = false
    let lines = Ref(0L)
    try {
      let file = @fs.open(path, mode=ReadOnly)
      opened = true
      defer file.close()
      if file.kind() == @fs.FileKind::Directory {
        @stdio.stderr.text.write("rev: " + path + ": 0: Is a directory\n")
        status = 1
      } else {
        reverse_reader(file, lines, delimiter~, profile~)
      }
    } catch {
      error => {
        let prefix = if opened {
          "rev: " + path + ": " + lines.val.to_string() + ": "
        } else {
          "rev: cannot open " + path + ": "
        }
        @stdio.stderr.text.write(prefix + error_message(error) + "\n")
        status = 1
      }
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}

///|
async fn reverse_reader(
  reader : &@io.BinaryReader,
  count : Ref[Int64],
  delimiter~ : Byte = b'\n',
  profile~ : @textwidth.Profile = CBytes,
  writer~ : &@io.BinaryWriter = @stdio.stdout,
) -> Unit {
  let lines = @stream.RecordReader::from_binary(reader, delimiter~)
  let output : RevOutput = {
    writer,
    delimiter,
    buffer: FixedArray::make(65536, b'\x00'),
    length: 0,
    pending: None,
    count,
    failed: false,
  }
  let mut invalid = false
  let consume = (data : BytesView, terminated : Bool) => {
    if !contains_non_ascii(data) {
      return output.append(data, terminated, data.length())
    }
    guard profile is Utf8 else {
      invalid = true
      return false
    }
    // append reads backwards. Reverse bytes within each valid scalar first
    // so that the resulting record reverses scalars and retains their encoding.
    let bytes = FixedArray::make(data.length(), b'\x00')
    let mut at = 0
    while at < data.length() {
      let (scalar, width) = profile.next(data, at)
      guard scalar is Some(_) else {
        invalid = true
        return false
      }
      for n in 0..<width {
        bytes[at + n] = data[at + width - 1 - n]
      }
      at += width
    }
    output.append(
      bytes.unsafe_reinterpret_as_bytes()[:],
      terminated,
      data.length(),
    )
  }
  let processing_error = try {
    while lines.next_batch() is Some(batch) {
      while !batch.each_while(consume) {
        if invalid {
          raise InvalidCRecord
        }
        output.flush()
        while output.pending is Some((data, terminated, remaining)) {
          if !output.append(data, terminated, remaining) {
            output.flush()
          }
        }
      }
    }
    None
  } catch {
    error => Some(error)
  }
  if !output.failed {
    output.flush()
  }
  if processing_error is Some(error) {
    raise error
  }
}

///|
fn error_message(error : Error) -> String {
  let error = @stream.transport_cause(error)
  match error {
    InvalidCRecord => "Invalid or incomplete multibyte or wide character"
    @os_error.OsError(kind, raw_code=code, ..) =>
      if kind is NotFound {
        "No such file or directory"
      } else if kind is AccessDenied {
        "Permission denied"
      } else if kind is NotDirectory {
        "Not a directory"
      } else if !@platform.is_windows() && code == 21 {
        "Is a directory"
      } else if !@platform.is_windows() && code == 9 {
        "Bad file descriptor"
      } else {
        error.to_string()
      }
    _ => error.to_string()
  }
}
