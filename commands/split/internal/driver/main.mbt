///|
async fn process(
  reader : &@io.BinaryReader,
  options : Options,
  known_size : Int64?,
) -> Unit {
  @async.with_task_group() <| group => {
    let outputs = Outputs::new(options, group)
    defer outputs.close()
    match options.layout {
      BytesPer(size) => split_bytes(reader, outputs, size)
      LinesPer(size) => split_lines(reader, outputs, size)
      LineBytes(size) => {
        let directory = @fs.tmpdir(prefix="split-")
        defer @dir.remove(directory, recursive=true)
        let spool = @fs.open(
          directory + "/record",
          mode=ReadWrite,
          create_mode=CreateNew,
          permission=0o600,
        )
        defer spool.close()
        split_line_bytes(reader, outputs, size, spool)
      }
      RoundRobin(count, selected) =>
        split_round_robin(reader, outputs, count, selected)
      Chunks(count, selected, lines) =>
        match known_size {
          Some(size) =>
            split_chunks(reader, outputs, size, count, selected, lines)
          None => {
            let directory = @fs.tmpdir(prefix="split-")
            defer @dir.remove(directory, recursive=true)
            let path = directory + "/input"
            let size = {
              let spool = @fs.open(
                path,
                mode=WriteOnly,
                create_mode=CreateNew,
                permission=0o600,
              )
              defer spool.close()
              let mut size = 0L
              let chunks = @stream.ChunkReader::new(reader, size=CHUNK_BYTES)
              while chunks.read() is Some(bytes) {
                spool.write(bytes)
                size = byte_position(size, bytes.length())
              }
              size
            }
            let spool = @fs.open(path, mode=ReadOnly)
            defer spool.close()
            split_chunks(spool, outputs, size, count, selected, lines)
          }
        }
    }
  }
}

///|
pub async fn run_main() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs()) catch {
    CliError(message~, option~, ..) => {
      @stdio.stderr.text.write("split: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("split \{MODULE_VERSION}\n")
    return
  }
  try {
    let options = options(parsed)
    let input = parsed.operands.get(0).unwrap_or("-")
    if input == "-" {
      process(@stdio.stdin, options, None)
    } else {
      let file = @fs.open(input, mode=ReadOnly)
      defer file.close()
      let size = if file.kind() == Regular { Some(file.size()) } else { None }
      process(file, options, size)
    }
  } catch {
    SplitError(status, message) => {
      @stdio.stderr.text.write("split: \{message}\n")
      @env.exit(status)
    }
    error => {
      @stdio.stderr.text.write("split: \{error}\n")
      @env.exit(1)
    }
  }
}
