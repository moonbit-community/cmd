///|
using @textwidth {type TabError, type TabStops}

///|
fn parse_tabs(values : Array[String]) -> TabStops raise TabError {
  TabStops::parse(values[:], default_width=DEFAULT_TABS)
}

///|
priv struct Expansion {
  stops : TabStops
  initial_only : Bool
  profile : @textwidth.Profile
  mut column : Int64
  mut convert : Bool
}

///|
/// Advance over the literal span before the next tab that needs expansion.
fn Expansion::next_tab(
  self : Expansion,
  data : BytesView,
  start : Int32,
) -> Int32 raise TabError {
  for i = start; self.convert && i < data.length(); {
    if data[i] == b'\t' {
      return i
    }
    let (ch, len) = self.profile.next(data, i)
    if self.initial_only && !@textwidth.is_blank(ch) {
      self.convert = false
      break
    }
    if ch is Some('\b') {
      self.column = (self.column - 1).max(0)
    } else {
      let width = if self.profile == CBytes && ch != Some('\u0000') {
        1L
      } else {
        @textwidth.cells(ch, fallback=1).to_int64()
      }
      if self.column > @int64.MAX_VALUE - width {
        raise @textwidth.TabError("input line is too long")
      }
      self.column += width
    }
    continue i + len
  }
  data.length()
}

///|
async fn Expansion::copy(
  self : Expansion,
  reader : &@io.BinaryReader,
  writer : &@io.BinaryWriter,
) -> Unit {
  let records = @stream.RecordReader::from_binary(reader)
  let out = @buffer.Buffer()
  while records.next_batch() is Some(batch) {
    while batch.next() is Some(line) {
      let data = line.data
      for i = 0; i < data.length(); {
        let tab = self.next_tab(data, i)
        out.write_bytesview(data[i:tab])
        if tab == data.length() {
          break
        }
        let stop = self.stops.next(self.column).unwrap_or(self.column + 1)
        while self.column < stop {
          if out.length() >= @stream.chunk_size {
            @stream.flush_binary(writer, out)
          }
          out.write_byte(b' ')
          self.column += 1
        }
        continue tab + 1
      }
      if line.terminated {
        out.write_byte(b'\n')
        self.column = 0
        self.convert = true
      }
    }
    @stream.flush_binary(writer, out)
  }
}

///|
pub async fn run_main() -> Unit {
  let argv = @env.args()[1:]
  if argv is ["--version"] {
    @stdio.stdout.text.write("expand \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(argv, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("expand: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let stops = parse_tabs(parsed.values("tabs")) catch {
    TabError(message) => {
      @stdio.stderr.text.write("expand: \{message}\n")
      @env.exit(1)
      return
    }
  }
  let state : Expansion = {
    stops,
    initial_only: parsed.contains("initial"),
    profile: @textwidth.current(),
    column: 0L,
    convert: true,
  }
  let sources = if parsed.operands.is_empty() { ["-"] } else { parsed.operands }
  let mut failed = false
  for path in sources {
    try {
      if path == "-" {
        state.copy(@stdio.stdin, @stdio.stdout)
      } else {
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        state.copy(file, @stdio.stdout)
      }
    } catch {
      @textwidth.TabError(message) => {
        @stdio.stderr.text.write("expand: \{message}\n")
        @env.exit(1)
        return
      }
      error => {
        @stdio.stderr.text.write(
          "expand: \{path}: \{@stream.transport_cause(error)}\n",
        )
        failed = true
      }
    }
  }
  if failed {
    @env.exit(1)
  }
}
