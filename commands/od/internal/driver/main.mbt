///|
priv suberror OdError {
  OdError(String)
}

///|
priv struct Settings {
  formats : Array[@format.Format]
  base : Int32
  width : Int32
  requested_width : Int32
  big : Bool
  skip : Int64
  remaining : Int64?
}

///|
fn last_option(
  parsed : @args.ParsedArgs,
  name : String,
  bare : String,
  default_value : String,
) -> String {
  match parsed.occurrences.get(name) {
    Some(values) => values[values.length() - 1].unwrap_or(bare)
    None => default_value
  }
}

///|
fn settings(parsed : @args.ParsedArgs) -> Settings raise OdError {
  let base = match
    parsed.last_value("address-radix").unwrap_or(DEFAULT_ADDRESS_RADIX) {
    "d" => 10
    "o" => 8
    "x" => 16
    "n" => 0
    _ => raise OdError("invalid address radix")
  }
  let big = match parsed.last_value("endian").unwrap_or(DEFAULT_ENDIAN) {
    "little" => false
    "big" => true
    _ => raise OdError("invalid byte order")
  }
  let formats : Array[@format.Format] = []
  let mut type_index = 0
  let types = parsed.values("format")
  for option in parsed.order {
    let spec = match option {
      "format" => {
        let t = types[type_index]
        type_index += 1
        t
      }
      "named" => "a"
      "octal-byte" => "o1"
      "character" => "c"
      "decimal" => "u2"
      "int" => "d4"
      "long" => "d8"
      "octal" => "o2"
      "signed" => "d2"
      "hex" => "x2"
      "float" => "fF"
      "double" | "double-F" => "fD"
      _ => continue
    }
    formats.append(
      @format.parse_formats(spec) catch {
        @format.FormatError(message) => raise OdError(message)
      },
    )
  }
  if parsed.contains("strings") && !formats.is_empty() {
    raise OdError("no type may be specified when dumping strings")
  }
  if formats.is_empty() && !parsed.contains("strings") {
    formats.append(
      @format.parse_formats("o2") catch {
        @format.FormatError(message) => raise OdError(message)
      },
    )
  }
  let requested_width = @string.parse_int(
    last_option(parsed, "width", "32", DEFAULT_WIDTH),
  ) catch {
    _ => raise OdError("invalid line width")
  }
  if requested_width < 0 || requested_width > 1048576 {
    raise OdError("line width must be between 1 and 1048576")
  }
  let mut type_width = 1
  for format in formats {
    type_width = type_width.max(format.size)
  }
  let width = if requested_width == 0 {
    Int32::max(16, type_width)
  } else if requested_width % type_width != 0 {
    type_width
  } else {
    requested_width
  }
  let skip = parse_count(
    parsed.last_value("skip-bytes").unwrap_or(DEFAULT_SKIP_BYTES),
  )
  let remaining = match parsed.last_value("read-bytes") {
    Some(n) => Some(parse_count(n))
    None => None
  }
  { formats, base, width, requested_width, big, skip, remaining, }
}

///|
fn Settings::dump(
  self : Settings,
  parsed : @args.ParsedArgs,
) -> (Array[String], Dump, Int64?) raise OdError {
  let (files, old_skip, label) = traditional_operands(parsed)
  let skip = old_skip.unwrap_or(self.skip)
  let label = label.map(start => start - skip)
  let dump : Dump = if parsed.contains("strings") {
    Strings({
      minimum: parse_count(
        last_option(parsed, "strings", DEFAULT_STRINGS, DEFAULT_STRINGS),
      ),
      base: self.base,
      label,
      pending: [],
      skip,
      remaining: self.remaining,
      offset: 0L,
      start: 0L,
    })
  } else {
    let rows = @dump.Rows::new(
      self.width,
      skip~,
      remaining=self.remaining,
      verbose=parsed.contains("output-duplicates"),
    )
    Rows(rows, (out, data, offset) => {
      out.write_string_utf8(
        @format.render_row(
          data,
          offset,
          self.width,
          self.formats,
          self.base,
          self.big,
          label~,
        ),
      )
    })
  }
  (if files.is_empty() { ["-"] } else { files }, dump, label)
}

///|
pub async fn run_main() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs()) catch {
    CliError(kind=MissingOptionValue, option="strings", ..) => {
      @stdio.stderr.text.write(
        "od: option requires an argument -- 'S'\nTry 'od --help' for more information.\n",
      )
      @env.exit(1)
      return
    }
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("od: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("od \{MODULE_VERSION}\n")
    return
  }
  let state = settings(parsed) catch {
    OdError(message) => {
      @stdio.stderr.text.write("od: \{message}\n")
      @env.exit(1)
      return
    }
  }
  let requested = state.requested_width
  if requested != 0 && requested != state.width {
    @stdio.stderr.text.write(
      "od: warning: invalid width \{requested}; using \{state.width} instead\n",
    )
  }
  let (sources, dump, label) = state.dump(parsed) catch {
    OdError(message) => {
      @stdio.stderr.text.write("od: \{message}\n")
      @env.exit(1)
      return
    }
  }
  let mut failed = false
  let mut opened = false
  for path in sources {
    if opened && dump.done() {
      break
    }
    try {
      if path == "-" {
        opened = true
        dump.read(@stdio.stdin)
      } else {
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        opened = true
        dump.read(file)
      }
    } catch {
      err => {
        @stdio.stderr.text.write("od: \{path}: \{err}\n")
        failed = true
      }
    }
  }
  let skip = match dump {
    Rows(rows, _) => rows.skip
    Strings(strings) => strings.skip
  }
  if opened && skip > 0L {
    @stdio.stderr.text.write("od: cannot skip past end of combined input\n")
    failed = true
  } else if opened && dump is Rows(rows, render) {
    @stdio.stdout.write(rows.finish(render))
    if state.base != 0 || label is Some(_) {
      @stdio.stdout.text.write(
        @format.labeled_address(rows.offset, state.base, label) + "\n",
      )
    }
  }
  if failed {
    @env.exit(1)
  }
}
