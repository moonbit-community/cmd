///|
pub async fn run_main() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("hexdump: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("hexdump \{MODULE_VERSION}\n")
    return
  }
  let (skip, remaining) = try {
    let skip = parse_count(parsed.last_value("skip").unwrap_or(DEFAULT_SKIP))
    let remaining = match parsed.last_value("length") {
      Some(n) => Some(parse_count(n))
      None => None
    }
    (skip, remaining)
  } catch {
    HexdumpError(message) => {
      @stdio.stderr.text.write("hexdump: \{message}\n")
      @env.exit(1)
      return
    }
  }
  let program = program(parsed) catch {
    HexdumpError(message) | @format.FormatError(message) => {
      @stdio.stderr.text.write("hexdump: \{message}\n")
      @env.exit(1)
      return
    }
    err => {
      @stdio.stderr.text.write("hexdump: \{err}\n")
      @env.exit(1)
      return
    }
  }
  if remaining == Some(0L) || program.block_size == 0 {
    return
  }
  let rows = @dump.Rows::new(
    program.block_size,
    skip~,
    remaining~,
    verbose=parsed.contains("no-squeezing"),
  )
  let render = (out, data, offset) => render_row(program, out, data, offset)
  let sources = if parsed.operands.is_empty() { ["-"] } else { parsed.operands }
  let mut failed = false
  for path in sources {
    if rows.skip == 0L && rows.remaining == Some(0L) {
      break
    }
    try {
      if path == "-" {
        rows.read(@stdio.stdin, @stdio.stdout, render)
      } else {
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        rows.read(file, @stdio.stdout, render)
      }
    } catch {
      err => {
        @stdio.stderr.text.write("hexdump: \{path}: \{err}\n")
        failed = true
      }
    }
  }
  @stdio.stdout.write(rows.finish(render))
  if rows.offset > 0L && program.final_unit is Some(unit) {
    @stdio.stdout.write(@format.render_final(unit, rows.offset))
  }
  if failed {
    @env.exit(1)
  }
}
