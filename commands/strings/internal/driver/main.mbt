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
  let expanded = expand_response_files(@env.args()[1:]) catch {
    Failure(message) => {
      @stdio.stderr.text.write("strings: " + message + "\n")
      @env.exit(1)
      return
    }
    err => raise err
  }
  let (args, numeric) = normalize(expanded)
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
  let mut data_only = false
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
      "data" => data_only = true
      "all" => data_only = false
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
  let target = match parsed.last_value("target") {
    None => @env.get_env_var("GNUTARGET")
    value => value
  }
  let prefix = parsed.contains("print-file-name")
  let separator = parsed
    .last_value("output-separator")
    .unwrap_or(DEFAULT_OUTPUT_SEPARATOR)
  let writer = @io.BufferedWriter(@stdio.stdout, size=65536)
  async fn scan(
    reader : &@io.BinaryReader,
    path : String,
    section : (Int64, Int64)?,
  ) -> Unit {
    @extract.write_runs(
      reader,
      writer,
      path,
      minimum,
      prefix,
      radix,
      encoding,
      whitespace~,
      separator~,
      section?,
    )
  }
  let mut failed = false
  if parsed.operands.is_empty() {
    scan(@stdio.stdin, "-", None) catch {
      err => {
        @stdio.stderr.text.write(
          "strings: -: \{@stream.transport_cause(err)}\n",
        )
        failed = true
      }
    }
  } else if parsed.operands.iter().all(path => path == "-") {
    @stdio.stderr.text.write(metadata_help())
    @env.exit(1)
    return
  }
  for path in parsed.operands {
    if path == "-" {
      data_only = false
      continue
    }
    try {
      let kind = @fs.kind(path, follow_symlink=true)
      if kind is Directory {
        @stdio.stderr.text.write("strings: Warning: '\{path}' is a directory\n")
        failed = true
        continue
      }
      let file = @fs.open(path, mode=ReadOnly)
      defer file.close()
      if data_only && file.kind() is Regular {
        let sections = @object.sections(file, path, target, message => {
          @stdio.stderr.text.write("strings: \{message}\n")
        })
        if !sections.is_empty() {
          for section in sections {
            match section {
              FileRange(offset, length) =>
                scan(file.at(offset), path, Some((offset, length)))
              Records(format, offset, length) => {
                let input = @io.MemoryReader(writer => {
                  @object.write_records(file, format, offset, length, writer)
                })
                defer input.close()
                scan(input, path, Some((offset, length)))
              }
              TekSection(image, address, length) => {
                let input = @io.MemoryReader(writer => {
                  image.write_section(address, length, writer)
                })
                defer input.close()
                scan(input, path, Some((0L, length)))
              }
            }
          }
          continue
        }
      }
      scan(file, path, None)
    } catch {
      err => {
        let message = match @stream.transport_cause(err) {
          @os_error.OsError(NotFound, ..) => "'\{path}': No such file"
          @os_error.OsError(AccessDenied, ..) => "\{path}: Permission denied"
          cause => "\{path}: \{cause}"
        }
        @stdio.stderr.text.write("strings: \{message}\n")
        failed = true
      }
    }
  }
  writer.flush()
  if failed {
    @env.exit(1)
  }
}
