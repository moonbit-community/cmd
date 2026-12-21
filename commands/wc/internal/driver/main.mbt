///|
priv suberror InputError {
  InputError(String)
}

///|
const READ_SIZE : Int32 = 1024 * 1024

///|
priv struct Counts {
  mut lines : Int64
  mut words : Int64
  mut chars : Int64
  mut bytes : Int64
  mut max_line_length : Int64
}

///|
fn Counts::new() -> Counts {
  { lines: 0, words: 0, chars: 0, bytes: 0, max_line_length: 0, }
}

///|
fn Counts::add(self : Counts, other : Counts) -> Unit {
  self.lines += other.lines
  self.words += other.words
  self.chars += other.chars
  self.bytes += other.bytes
  self.max_line_length = Int64::max(self.max_line_length, other.max_line_length)
}

///|
fn is_space_byte(b : Byte) -> Bool {
  b is (b' ' | b'\t'..<=b'\r')
}

///|
async fn count_reader(
  reader : &@io.BinaryReader,
  selection : Selection,
  counts? : Counts,
  profile~ : @textwidth.Profile = CBytes,
  posix~ : Bool = false,
) -> Counts {
  let counts = match counts {
    Some(counts) => counts
    None => Counts::new()
  }
  if profile == Utf8 &&
    (selection.words || selection.chars || selection.max_line_length) {
    count_utf8(reader, counts, selection, posix~)
    return counts
  }
  let buffer = FixedArray::make(READ_SIZE, b'\x00')
  let data = buffer.unsafe_reinterpret_as_bytes()
  let mut in_word = false
  let mut line_width : Int64 = 0
  defer {
    counts.max_line_length = Int64::max(counts.max_line_length, line_width)
  }
  while reader.read_into(buffer.mut_view()) is count && count > 0 {
    let chunk = data[:count]
    if selection.bytes {
      counts.bytes += count.to_int64()
    }
    if selection.chars {
      counts.chars += count.to_int64()
    }
    if selection.lines && !selection.words && !selection.max_line_length {
      counts.lines += @bytesearch.count(b'\n', buffer, 0, count).to_int64()
    } else if selection.words && !selection.max_line_length {
      let mut offset = 0
      let mut lines = 0
      let mut words = 0
      while offset + 16 <= count {
        let block = @simd.v128_load(buffer, offset)
        let spaces = @simd.i8x16_bitmask(
          @simd.v128_or_(
            @simd.i8x16_eq(block, @simd.i8x16_splat(b' ')),
            @simd.v128_and_(
              @simd.i8x16_ge_u(block, @simd.i8x16_splat(b'\t')),
              @simd.i8x16_le_u(block, @simd.i8x16_splat(b'\r')),
            ),
          ),
        )
        // A word starts at a non-space byte preceded by space, including the
        // carried final-byte classification from the preceding vector/read.
        let preceding_space = if in_word { 0 } else { 1 }
        words += ((spaces ^ 0xFFFF) & ((spaces << 1) | preceding_space)).popcnt()
        in_word = (spaces & 0x8000) == 0
        if selection.lines {
          lines += @simd.i8x16_bitmask(
            @simd.i8x16_eq(block, @simd.i8x16_splat(b'\n')),
          ).popcnt()
        }
        offset += 16
      }
      while offset < count {
        let byte = buffer[offset]
        if selection.lines && byte == b'\n' {
          lines += 1
        }
        if is_space_byte(byte) {
          in_word = false
        } else if !in_word {
          words += 1
          in_word = true
        }
        offset += 1
      }
      counts.words += words.to_int64()
      counts.lines += lines.to_int64()
    } else if selection.lines || selection.words || selection.max_line_length {
      for b in chunk {
        if selection.lines && b is b'\n' {
          counts.lines += 1
        }
        if selection.max_line_length {
          if b is b'\n' {
            counts.max_line_length = Int64::max(
              counts.max_line_length,
              line_width,
            )
            line_width = 0
          } else if b is b'\t' {
            line_width += 8 - line_width % 8
          } else if b.to_int() >= 0x20 && b.to_int() <= 0x7E {
            line_width += 1
          }
        }
        if selection.words {
          if is_space_byte(b) {
            in_word = false
          } else if !in_word {
            in_word = true
            counts.words += 1
          }
        }
      }
    }
  }
  counts
}

///|
priv struct Selection {
  lines : Bool
  words : Bool
  chars : Bool
  bytes : Bool
  max_line_length : Bool
}

///|
fn pad_left(text : String, width : Int32) -> String {
  let output = StringBuilder()
  for _ in 0..<(width - text.length()) {
    output.write_char(' ')
  }
  output.write_string(text)
  output.to_string()
}

///|
fn render_counts(
  counts : Counts,
  selection : Selection,
  name : String?,
  width : Int32,
) -> String {
  let parts : Array[String] = []
  if selection.lines {
    parts.push(pad_left(counts.lines.to_string(), width))
  }
  if selection.words {
    parts.push(pad_left(counts.words.to_string(), width))
  }
  if selection.chars {
    parts.push(pad_left(counts.chars.to_string(), width))
  }
  if selection.bytes {
    parts.push(pad_left(counts.bytes.to_string(), width))
  }
  if selection.max_line_length {
    parts.push(pad_left(counts.max_line_length.to_string(), width))
  }
  if name is Some(n) {
    parts.push(
      if n.contains("\n") {
        @quoting.shell_name(n, colon=true)
      } else {
        n
      },
    )
  }
  parts.join(" ")
}

///|
async fn count_width(files : Array[String], selection : Selection) -> Int32 {
  let counters = [
      selection.lines,
      selection.words,
      selection.chars,
      selection.bytes,
      selection.max_line_length,
    ]
    .filter(value => value)
    .length()
  if files.is_empty() || (files.length() == 1 && counters == 1) {
    return 1
  }
  let mut minimum = 1
  let mut size : UInt64 = 0
  for path in files {
    let bytes = if path == "-" {
      @terminal.regular_stdin_size() catch {
        _ => None
      }
    } else {
      try {
        if @async_fs.kind(path) is Regular {
          Some(@async_fs.file_size(path))
        } else {
          None
        }
      } catch {
        _ => continue
      }
    }
    match bytes {
      Some(bytes) => {
        let next = size + bytes.reinterpret_as_uint64()
        size = if next < size { 0xFFFFFFFFFFFFFFFFUL } else { next }
      }
      None => minimum = 7
    }
  }
  let mut width = 1
  while size >= 10 {
    size /= 10
    width += 1
  }
  width.max(minimum)
}

///|
priv enum TotalMode {
  Auto
  Always
  Only
  Never
}

///|
fn parse_total_mode(value : String) -> TotalMode raise @args.CliError {
  match
    @args.gnu_choice("--total", value, [
      ["auto"],
      ["always"],
      ["only"],
      ["never"],
    ]) {
    "auto" => Auto
    "always" => Always
    "only" => Only
    _ => Never
  }
}

///|
fn nul_file_names(data : Bytes) -> Array[String] raise {
  let names : Array[String] = []
  let mut start = 0
  for index, byte in data {
    if byte is b'\x00' {
      names.push(@utf8.decode(data[start:index].to_owned()))
      start = index + 1
    }
  }
  if start < data.length() {
    names.push(@utf8.decode(data[start:].to_owned()))
  }
  names
}

///|
async fn read_file_list(path : String) -> Array[String] {
  let file = if path == "-" {
    None
  } else {
    Some(
      @async_fs.open(path, mode=ReadOnly) catch {
        error =>
          raise InputError(
            "cannot open " +
            @quoting.shell_name(path, force=true) +
            " for reading: " +
            io_reason(error),
          )
      },
    )
  }
  defer (if file is Some(f) { f.close() })
  let reader : &@io.BinaryReader = match file {
    Some(f) if f.kind() is Directory =>
      raise InputError(
        @quoting.shell_name(path, colon=true) + ": read error: Is a directory",
      )
    Some(f) => (f : &@io.BinaryReader)
    None => (@stdio.stdin : &@io.BinaryReader)
  }
  let data = reader.read_all() catch {
    error =>
      raise InputError(
        @quoting.shell_name(path, colon=true) +
        ": read error: " +
        io_reason(error),
      )
  }
  nul_file_names(data)
}

///|
fn io_reason(error : Error) -> String {
  let error = @stream.transport_cause(error)
  match error {
    @os_error.OsError(kind, ..) =>
      if kind is NotFound {
        "No such file or directory"
      } else if kind is AccessDenied {
        "Permission denied"
      } else if kind is NotDirectory {
        "Not a directory"
      } else {
        error.to_string()
      }
    _ => error.to_string()
  }
}

///|
fn input_error(path : String, error : Error) -> String {
  "wc: " + @quoting.shell_name(path, colon=true) + ": " + io_reason(error)
}

///|
async fn read_counted(
  reader : &@io.BinaryReader,
  path : String,
  selection : Selection,
  profile~ : @textwidth.Profile,
  posix~ : Bool,
) -> (Counts, String?) {
  let counts = Counts::new()
  let error = try {
    ignore(count_reader(reader, selection, counts~, profile~, posix~))
    None
  } catch {
    error => Some(input_error(path, error))
  }
  (counts, error)
}

///|
async fn count_source(
  path : String,
  selection : Selection,
  profile~ : @textwidth.Profile,
  posix~ : Bool,
  on_open : async () -> Unit,
) -> (Counts, String?) {
  if path == "-" {
    on_open()
    read_counted(@stdio.stdin, path, selection, profile~, posix~)
  } else {
    let file = @async_fs.open(path, mode=ReadOnly) catch {
      error => raise InputError(input_error(path, error))
    }
    defer file.close()
    on_open()
    if file.kind() == Directory {
      (
        Counts::new(),
        Some(
          "wc: " + @quoting.shell_name(path, colon=true) + ": Is a directory",
        ),
      )
    } else {
      read_counted(file, path, selection, profile~, posix~)
    }
  }
}

///|
pub async fn run_main() -> Unit {
  let flags : Set[String] = Set([])
  let mut mode = Auto
  let mut files_from : String? = None
  let posix = @env.get_env_var("POSIXLY_CORRECT") is Some(_)
  let operands = @args.scan_gnu_options(
    @env.args()[1:],
    option_specs(),
    posix~,
    (name, value) => {
      match name {
        "files0-from" => files_from = value
        "total" => mode = parse_total_mode(value.unwrap())
        _ => flags.insert(name)
      }
      name == "help" || name == "version"
    },
  ) catch {
    CliError(message~, ..) => {
      @stdio.stderr.text.write(
        "wc: " + message + "\nTry 'wc --help' for more information.\n",
      )
      @env.exit(1)
      return
    }
  }
  if flags.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if flags.contains("version") {
    @stdio.stdout.text.write("wc \{MODULE_VERSION}\n")
    return
  }
  let lines = flags.contains("lines")
  let words = flags.contains("words")
  let chars = flags.contains("chars")
  let bytes = flags.contains("bytes")
  let max_line_length = flags.contains("max-line-length")
  let selection : Selection = if lines ||
    words ||
    chars ||
    bytes ||
    max_line_length {
    { lines, words, chars, bytes, max_line_length, }
  } else {
    {
      lines: true,
      words: true,
      chars: false,
      bytes: true,
      max_line_length: false,
    }
  }
  if files_from is Some(_) && operands is [first, ..] {
    @stdio.stderr.text.write(
      "wc: extra operand " +
      @quoting.shell_name(first, force=true) +
      "\nfile operands cannot be combined with --files0-from\nTry 'wc --help' for more information.\n",
    )
    @env.exit(1)
    return
  }
  let files = match files_from {
    Some(path) =>
      read_file_list(path) catch {
        InputError(message) => {
          @stdio.stderr.text.write("wc: " + message + "\n")
          @env.exit(1)
          return
        }
        err => {
          @stdio.stderr.text.write("wc: \{err}\n")
          @env.exit(1)
          return
        }
      }
    None => operands
  }
  let implicit_stdin = files.is_empty() && files_from is None
  let sources = if implicit_stdin { ["-"] } else { files }
  let width = if mode is Only { 1 } else { count_width(sources, selection) }
  let profile = @textwidth.current()
  let mut report_lines = flags.contains("debug") &&
    selection.lines &&
    !selection.words &&
    !selection.max_line_length &&
    !(selection.chars && profile is Utf8)
  async fn report_backend() {
    if report_lines {
      @stdio.stderr.text.write(
        "wc: using WebAssembly SIMD128 for line counting\n",
      )
      report_lines = false
    }
  }
  let total = Counts::new()
  let mut failed = false
  for index, path in sources {
    if path == "" {
      let prefix = match files_from {
        Some(list) =>
          @quoting.shell_name(list, colon=true) +
          ":" +
          (index + 1).to_string() +
          ": "
        None => ""
      }
      @stdio.stderr.text.write(
        "wc: " + prefix + "invalid zero-length file name\n",
      )
      failed = true
      continue
    }
    if path == "-" && files_from == Some("-") {
      @stdio.stderr.text.write(
        "wc: when reading file names from standard input, no file name of '-' allowed\n",
      )
      failed = true
      continue
    }
    let (counts, error) = count_source(
      path,
      selection,
      profile~,
      posix~,
      report_backend,
    ) catch {
      InputError(message) => {
        @stdio.stderr.text.write(message + "\n")
        failed = true
        continue
      }
      error => raise error
    }
    if error is Some(message) {
      @stdio.stderr.text.write(message + "\n")
      failed = true
    }
    total.add(counts)
    if !(mode is Only) {
      let name = if implicit_stdin { None } else { Some(path) }
      @stdio.stdout.text.write(
        render_counts(counts, selection, name, width) + "\n",
      )
    }
  }
  if mode is (Always | Only) || (mode is Auto && files.length() > 1) {
    @stdio.stdout.text.write(
      render_counts(
        total,
        selection,
        if mode is Only {
          None
        } else {
          Some("total")
        },
        width,
      ) +
      "\n",
    )
  }
  if failed {
    @env.exit(1)
  }
}
