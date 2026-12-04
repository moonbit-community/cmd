///|
fn parse_radix(value : String) -> Int32? {
  match value {
    "d" => Some(10)
    "o" => Some(8)
    "x" => Some(16)
    _ => None
  }
}

///|
pub async fn run_main() -> Unit {
  let (args, numeric) = normalize(@env.args()[1:])
  let parsed = @cli.parse(args, option_specs()) catch {
    @cli.CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("strings: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  let lengths = parsed.values("bytes").iter()
  let encodings = parsed.values("encoding").iter()
  let radices = parsed.values("radix").iter()
  let displays = parsed.values("unicode").iter()
  let mut unicode : @extract.UnicodeDisplay? = None
  let mut minimum = DEFAULT_BYTES.to_int64()
  let mut encoding = Some(@extract.SevenBit)
  let mut radix : Int32? = None
  for option in parsed.order {
    match option {
      "help" => {
        @stdio.stdout.text.write(metadata_help())
        return
      }
      "version" => {
        @stdio.stdout.text.write("strings \{MODULE_VERSION}\n")
        return
      }
      "bytes" =>
        minimum = minimum_length(lengths.next().unwrap()) catch {
          Failure(message) => {
            @stdio.stderr.text.write("strings: \{message}\n")
            @env.exit(1)
            return
          }
        }
      "encoding" => {
        let value = encodings.next().unwrap()
        if value.length() > 1 {
          @stdio.stderr.text.write("strings: invalid encoding\n")
          @env.exit(1)
          return
        }
        encoding = @extract.Encoding::parse(value)
      }
      "unicode" => {
        let value = displays.next().unwrap()
        unicode = match value {
          "default" | "d" => None
          "locale" | "l" => Some(Locale)
          "invalid" | "i" => Some(Invalid)
          "hex" | "x" => Some(Hex)
          "escape" | "e" => Some(Escape(highlight=false))
          "highlight" | "h" =>
            Some(
              Escape(
                highlight=@platform.terminal_output_enabled(IfTerminal, Stdout),
              ),
            )
          _ => {
            @stdio.stderr.text.write(
              "strings: invalid argument to -U/--unicode: \{value}\n",
            )
            @env.exit(1)
            return
          }
        }
      }
      "radix" => {
        radix = parse_radix(radices.next().unwrap())
        if radix is None {
          @stdio.stderr.text.write("strings: invalid radix\n")
          @env.exit(1)
          return
        }
      }
      "octal" => radix = Some(8)
      _ => ()
    }
  }
  if numeric is Some(value) {
    minimum = minimum_length(value) catch {
      Failure(message) => {
        @stdio.stderr.text.write("strings: \{message}\n")
        @env.exit(1)
        return
      }
    }
  }
  if unicode is Some(display) {
    encoding = Some(Unicode(display))
  }
  guard encoding is Some(encoding) else {
    @stdio.stderr.text.write("strings: invalid encoding\n")
    @env.exit(1)
    return
  }
  let whitespace = parsed.contains("include-all-whitespace")
  // GNU's bare '-' selects whole-file scanning, rather than adding stdin
  // between file operands. With no remaining files, read stdin once.
  let files = parsed.operands.filter(path => path != "-")
  let sources = if files.is_empty() { ["-"] } else { files }
  let prefix = parsed.contains("print-file-name")
  let separator = parsed
    .last_value("output-separator")
    .unwrap_or(DEFAULT_OUTPUT_SEPARATOR)
  let writer = @io.BufferedWriter(@stdio.stdout, size=65536)
  let mut failed = false
  for path in sources {
    try {
      if path == "-" {
        @extract.write_runs(
          @stdio.stdin,
          writer,
          path,
          minimum,
          prefix,
          radix,
          encoding,
          whitespace~,
          separator~,
        )
      } else {
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        @extract.write_runs(
          file,
          writer,
          path,
          minimum,
          prefix,
          radix,
          encoding,
          whitespace~,
          separator~,
        )
      }
    } catch {
      err => {
        @stdio.stderr.text.write(
          "strings: \{path}: \{@stream.transport_cause(err)}\n",
        )
        failed = true
      }
    }
  }
  writer.flush()
  if failed {
    @env.exit(1)
  }
}
