///|
using @textwidth {type TabError, type TabStops}

///|
fn parse_tabs(values : Array[String]) -> TabStops raise TabError {
  TabStops::parse(values[:], default_width=DEFAULT_TABS)
}

///|
priv enum Position {
  AfterBlank
  AfterText
  Literal
}

///|
priv struct Unexpand {
  stops : TabStops
  all : Bool
  profile : @textwidth.Profile
  mut column : Int64
  mut position : Position
  pending : Array[Byte]
  mut isolated : Bool
}

///|
fn Unexpand::new(
  stops : TabStops,
  all : Bool,
  profile : @textwidth.Profile,
) -> Unexpand {
  {
    stops,
    all,
    profile,
    column: 0L,
    position: AfterBlank,
    pending: [],
    isolated: false,
  }
}

///|
fn Unexpand::flush(self : Unexpand, out : @buffer.Buffer) -> Unit {
  if self.isolated && self.pending.length() > 1 {
    self.pending[0] = b'\t'
  }
  for byte in self.pending {
    out.write_byte(byte)
  }
  self.pending.clear()
  self.isolated = false
}

///|
fn Unexpand::line(
  self : Unexpand,
  data : BytesView,
  terminated : Bool,
  out : @buffer.Buffer,
) -> Unit raise TabError {
  for i = 0; i < data.length(); {
    if self.position is Literal {
      out.write_bytesview(data[i:])
      break
    }
    let (ch, len) = self.profile.next(data, i)
    let raw = data[i:i + len]
    if @textwidth.is_blank(ch) {
      guard self.stops.next(self.column) is Some(stop) else {
        self.flush(out)
        self.position = Literal
        out.write_bytesview(data[i:])
        break
      }
      if ch is Some('\t') {
        self.column = stop
      } else {
        self.column += @textwidth.cells(ch, fallback=1).to_int64()
        if self.column != stop || self.position is AfterText {
          // A single space reaching a stop stays literal unless another blank follows.
          if self.column == stop {
            self.isolated = true
          }
          for byte in raw {
            self.pending.push(byte)
          }
          self.position = AfterBlank
          continue i + len
        }
      }
      if self.isolated {
        out.write_byte(b'\t')
      }
      out.write_byte(b'\t')
      self.pending.clear()
      self.isolated = false
      self.position = AfterBlank
    } else {
      self.flush(out)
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
      self.position = if self.all { AfterText } else { Literal }
      out.write_bytesview(raw)
    }
    continue i + len
  }
  if terminated {
    self.flush(out)
    out.write_byte(b'\n')
    self.column = 0
    self.position = AfterBlank
  }
}

///|
async fn Unexpand::copy(
  self : Unexpand,
  reader : &@io.BinaryReader,
  writer : &@io.BinaryWriter,
) -> Unit {
  let records = @stream.RecordReader::from_binary(reader)
  let out = @buffer.Buffer()
  while records.next_batch() is Some(batch) {
    while batch.next() is Some(line) {
      self.line(line.data, line.terminated, out)
    }
    @stream.flush_binary(writer, out)
  }
}

///|
pub async fn run_main() -> Unit {
  let argv = @env.args()[1:]
  if argv is ["--version"] {
    @stdio.stdout.text.write("unexpand \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(argv, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("unexpand: \{message}: '\{option}'\n")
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
      @stdio.stderr.text.write("unexpand: \{message}\n")
      @env.exit(1)
      return
    }
  }
  let all = (parsed.contains("all") || parsed.contains("tabs")) &&
    !parsed.contains("first-only")
  let state = Unexpand::new(stops, all, @textwidth.current())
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
        @stdio.stderr.text.write("unexpand: \{message}\n")
        @env.exit(1)
        return
      }
      error => {
        @stdio.stderr.text.write(
          "unexpand: \{path}: \{@stream.transport_cause(error)}\n",
        )
        failed = true
      }
    }
  }
  let tail = @buffer.Buffer()
  state.flush(tail)
  @stream.flush_binary(@stdio.stdout, tail)
  if failed {
    @env.exit(1)
  }
}
