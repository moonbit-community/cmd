///|
priv enum InputSource {
  Stdin
  File(String)
  Inline(String)
}

///|
priv struct CliOptions {
  query : String
  input : InputSource
}

///|
priv enum CliParseResult {
  Help
  Error(String)
  Run(CliOptions)
}

///|
fn parse_cli(args : ArrayView[String]) -> CliParseResult {
  let mut input_opt : InputSource? = None
  let mut index = 0
  while index < args.length() {
    let arg = args[index]
    if metadata_option_matches("help", arg) {
      return Help
    }
    if metadata_option_matches("file", arg) {
      if index + 1 >= args.length() {
        return Error("Missing path after --file")
      }
      if input_opt is Some(_) {
        return Error("Multiple inputs provided")
      }
      input_opt = Some(File(args[index + 1]))
      index = index + 2
      continue
    }
    if arg == "--" {
      index = index + 1
      break
    }
    if arg.has_prefix("-") {
      return Error("Unknown option: \"" + arg + "\"")
    }
    break
  }
  if index >= args.length() {
    return Error("Missing query")
  }
  let query = args[index]
  index = index + 1
  if index < args.length() {
    if input_opt is Some(_) {
      return Error("Multiple inputs provided")
    }
    let inline = args[index]
    if inline == "-" {
      input_opt = Some(Stdin)
    } else {
      input_opt = Some(Inline(inline))
    }
    index = index + 1
  }
  if index < args.length() {
    return Error("Too many arguments")
  }
  let input = match input_opt {
    Some(source) => source
    None => Stdin
  }
  Run({ query, input, })
}

///|
async fn emit_record(query : @engine.Filter, line : StringView) -> Unit {
  let input = @json.parse(line.strip_suffix("\r").unwrap_or(line)) catch {
    _ => return
  }
  for value in query.apply(input) {
    @stdio.stdout.text.write(value.stringify() + "\n")
  }
}

///|
async fn filter_stream(
  query : @engine.Filter,
  reader : &@io.BinaryReader,
  decode : (BytesView) -> String raise,
) -> Unit {
  while reader.read_until(b"\n") is Some(line) {
    emit_record(query, decode(line[:])[:])
  }
}

///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  if args.length() == 1 && args[0] == "--version" {
    @stdio.stdout.text.write("jqlog \{MODULE_VERSION}\n")
    return
  }
  match parse_cli(args) {
    Help => {
      @stdio.stdout.text.write(metadata_help())
      return
    }
    Error(msg) => {
      @stdio.stderr.text.write("Error: " + msg + "\n")
      @stdio.stderr.text.write(metadata_help())
      @env.exit(2)
      return
    }
    Run(options) =>
      try {
        match options.input {
          File(path) => {
            let file = @fs.open(path, mode=ReadOnly)
            defer file.close()
            filter_stream(@engine.compile(options.query), file, bytes => {
              @utf8.decode_lossy(bytes)
            })
          }
          Stdin =>
            filter_stream(@engine.compile(options.query), @stdio.stdin, bytes => {
              @utf8.decode(bytes)
            })
          Inline(text) => {
            let query = @engine.compile(options.query)
            for line in text.split("\n") {
              emit_record(query, line)
            }
          }
        }
      } catch {
        err => {
          @stdio.stderr.text.write("Error: \{err}\n")
          @env.exit(2)
          return
        }
      }
  }
}
