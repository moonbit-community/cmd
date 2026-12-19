///|
// Strategy: cmp-quiet-chunks

///|
priv suberror CliError {
  CliError(String)
}

///|
fn parse_count(text : StringView, option : String) -> Int64 raise CliError {
  let value = @string.parse_int64(text) catch {
    _ => raise CliError("cmp: invalid \{option}: '\{text}'")
  }
  if value < 0 {
    raise CliError("cmp: invalid \{option}: '\{text}'")
  }
  value
}

///|
fn parse_skips(text : String) -> (Int64, Int64) raise CliError {
  match text.split_once(":") {
    None => {
      let value = parse_count(text, "skip")
      (value, value)
    }
    Some((_, right)) if right.contains(":") =>
      raise CliError("cmp: invalid skip: '\{text}'")
    Some((left, right)) =>
      (parse_count(left, "skip"), parse_count(right, "skip"))
  }
}

///|
async fn drop_bytes(reader : &@io.BinaryReader, count : Int64) -> Unit {
  let mut remaining = count
  while remaining > 0 {
    let request = if remaining > 0x3FFF_FFFF {
      0x3FFF_FFFF
    } else {
      remaining.to_int()
    }
    reader.drop_exactly(request) catch {
      UnexpectedEof => return
      error => raise error
    }
    remaining -= request.to_int64()
  }
}

///|
fn visible_byte(byte : Byte) -> String {
  let mut code = byte.to_int()
  let mut prefix = ""
  if code >= 128 {
    prefix = "M-"
    code -= 128
  }
  if code < 32 {
    prefix + "^" + (code + 64).unsafe_to_char().to_string()
  } else if code == 127 {
    prefix + "^?"
  } else {
    prefix + code.unsafe_to_char().to_string()
  }
}

///|
fn first_difference(
  left_name : String,
  right_name : String,
  position : Int64,
  line : Int64,
  left : Byte,
  right : Byte,
  print_bytes : Bool,
) -> String {
  let unit = if print_bytes { "byte" } else { "char" }
  let prefix = "\{left_name} \{right_name} differ: \{unit} \{position}, line \{line}"
  if print_bytes {
    prefix +
    " is \{pad_left(left.to_int().to_string(radix=8), 3)} \{visible_byte(left)} \{pad_left(right.to_int().to_string(radix=8), 3)} \{visible_byte(right)}\n"
  } else {
    prefix + "\n"
  }
}

///|
fn verbose_difference(
  position : Int64,
  left : Byte,
  right : Byte,
  width : Int32,
  print_bytes : Bool,
) -> String {
  let prefix = "\{pad_left(position.to_string(), width)} \{pad_left(left.to_int().to_string(radix=8), 3)}"
  let right_octal = pad_left(right.to_int().to_string(radix=8), 3)
  if print_bytes {
    let shown = visible_byte(left)
    prefix +
    " " +
    shown +
    " ".repeat(4 - shown.length()) +
    " " +
    right_octal +
    " " +
    visible_byte(right) +
    "\n"
  } else {
    prefix + " " + right_octal + "\n"
  }
}

///|
async fn offset_width(
  sources : Array[String],
  skips : (Int64, Int64),
  limit : Int64?,
) -> Int32 {
  let mut maximum = limit.unwrap_or(9223372036854775807L)
  for index, source in sources {
    if source == "-" {
      continue
    }
    try {
      if @fs.kind(source) == Regular {
        let size = @fs.file_size(source)
        let skip = if index == 0 { skips.0 } else { skips.1 }
        maximum = maximum.min((size - skip).max(0L))
      }
    } catch {
      _ => ()
    }
  }
  maximum.to_string().length()
}

///|
priv enum Report {
  Quiet
  First(print_bytes~ : Bool)
  List(width~ : Int32, print_bytes~ : Bool)
}

///|
async fn compare_readers(
  left : &@io.BinaryReader,
  right : &@io.BinaryReader,
  left_name : String,
  right_name : String,
  report : Report,
  limit : Int64?,
  skip_left : Int64,
  skip_right : Int64,
) -> Bool {
  drop_bytes(left, skip_left)
  drop_bytes(right, skip_right)
  let left_chunks = @stream.ChunkReader::new(left)
  let right_chunks = @stream.ChunkReader::new(right)
  let mut a : BytesView = b""
  let mut b : BytesView = b""
  let maximum = limit.unwrap_or(9223372036854775807L)
  let mut compared = 0L
  let mut line = 1L
  let mut different = false
  let mut line_start = true
  while compared < maximum {
    if a.is_empty() {
      a = left_chunks.read().unwrap_or(b"")[:]
    }
    if b.is_empty() {
      b = right_chunks.read().unwrap_or(b"")[:]
    }
    if a.is_empty() && b.is_empty() {
      break
    }
    if a.is_empty() || b.is_empty() {
      if !(report is Quiet) {
        let shorter = if a.is_empty() { left_name } else { right_name }
        let ending = if compared == 0 {
          " which is empty"
        } else if report is List(..) {
          " after byte \{compared}"
        } else if line_start {
          " after byte \{compared}, line \{line - 1}"
        } else {
          " after byte \{compared}, in line \{line}"
        }
        let name = @quoting.locale_quote(@utf8.encode(shorter)[:])
        @stdio.stderr.text.write("cmp: EOF on \{name}\{ending}\n")
      }
      return true
    }
    let take = (maximum - compared)
      .min(a.length().min(b.length()).to_int64())
      .to_int()
    match report {
      Quiet => if a[:take] != b[:take] { return true }
      First(print_bytes~) => {
        for i in 0..<take {
          if a[i] != b[i] {
            let position = compared + i.to_int64() + 1
            @stdio.stdout.text.write(
              first_difference(
                left_name,
                right_name,
                position,
                line,
                a[i],
                b[i],
                print_bytes,
              ),
            )
            return true
          }
          if a[i] == b'\n' {
            line += 1
          }
        }
        line_start = a[take - 1] == b'\n'
      }
      List(width~, print_bytes~) =>
        for i in 0..<take {
          if a[i] != b[i] {
            different = true
            let position = compared + i.to_int64() + 1
            @stdio.stdout.text.write(
              verbose_difference(position, a[i], b[i], width, print_bytes),
            )
          }
        }
    }
    a = a[take:]
    b = b[take:]
    compared += take.to_int64()
  }
  different
}

///|
fn pad_left(text : String, width : Int32) -> String {
  if text.length() >= width {
    text
  } else {
    " ".repeat(width - text.length()) + text
  }
}

///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  let parsed = @args.parse(args, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("cmp: \{message}: '\{option}'\n")
      @env.exit(2)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("cmp \{MODULE_VERSION}\n")
    return
  }
  let files = parsed.operands
  let silent = parsed.contains("silent") || parsed.contains("quiet")
  let verbose = parsed.contains("verbose")
  if silent && verbose {
    @stdio.stderr.text.write("cmp: options -l and -s are incompatible\n")
    @env.exit(2)
    return
  }
  let (limit, skips) = try {
    let limit = parsed
      .last_value("bytes")
      .map(value => parse_count(value, "byte limit"))
    let skips = parsed
      .last_value("ignore-initial")
      .map(parse_skips)
      .unwrap_or((0L, 0L))
    (limit, skips)
  } catch {
    CliError(message) => {
      @stdio.stderr.text.write(message + "\n")
      @env.exit(2)
      return
    }
  }
  if files.length() < 1 || files.length() > 2 {
    @stdio.stderr.text.write("cmp: expected two distinct input sources\n")
    @env.exit(2)
    return
  }
  let sources = if files.length() == 1 { [files[0], "-"] } else { files }
  if sources[0] == "-" && sources[1] == "-" {
    @stdio.stderr.text.write("cmp: expected two distinct input sources\n")
    @env.exit(2)
    return
  }
  let print_bytes = parsed.contains("print-bytes")
  let report : Report = if silent {
    Quiet
  } else if verbose {
    List(width=offset_width(sources, skips, limit), print_bytes~)
  } else {
    First(print_bytes~)
  }
  let different = @compare.with_inputs(sources[0], sources[1], (left, right) => {
    compare_readers(
      left,
      right,
      sources[0],
      sources[1],
      report,
      limit,
      skips.0,
      skips.1,
    )
  }) catch {
    err => {
      @stdio.stderr.text.write("cmp: \{@stream.transport_cause(err)}\n")
      @env.exit(2)
      return
    }
  }
  if different {
    @env.exit(1)
  }
}
