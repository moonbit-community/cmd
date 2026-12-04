///|
fn parse_gzip_args(
  args : ArrayView[String],
) -> @args.ParsedArgs raise @args.CliError {
  // The shared specs name every flag; numeric levels 2..8 are short-only.
  for arg in args {
    if arg == "--" {
      break
    }
    for digit in ["2", "3", "4", "5", "6", "7", "8"] {
      if arg == "--" + digit || arg.has_prefix("--" + digit + "=") {
        raise @args.CliError(
          kind=UnknownOption,
          option=arg[2:].to_owned(),
          message="unknown option",
        )
      }
    }
  }
  @args.parse(args, compression_options())
}

///|
fn gzip_level(parsed : @args.ParsedArgs) -> Int32 {
  match
    parsed.last_occurrence(["fast", "2", "3", "4", "5", "6", "7", "8", "best"]) {
    Some("fast") => 1
    Some("2") => 2
    Some("3") => 3
    Some("4") => 4
    Some("5") => 5
    Some("7") => 7
    Some("8") => 8
    Some("best") => 9
    _ => 6
  }
}

///|
pub async fn run(
  command : String,
  args : ArrayView[String],
  version : String,
) -> Int32 {
  let parsed = parse_gzip_args(args) catch {
    @args.CliError(message~, option~, ..) => {
      @stdio.stderr.text.write("\{command}: \{message}: '\{option}'\n")
      return 2
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(help(command))
    return 0
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("\{command} \{version}\n")
    return 0
  }
  let level = gzip_level(parsed)
  let test_only = parsed.contains("test")
  let decompress = command != "gzip" ||
    parsed.contains("decompress") ||
    test_only
  let named = parsed.operands.any(path => path != "-")
  if named && !test_only && command != "zcat" && !parsed.contains("stdout") {
    @stdio.stderr.text.write(
      "\{command}: in-place replacement is unsupported; use -c\n",
    )
    return 2
  }
  let name_option = parsed.last_occurrence(["name", "no-name"])
  let save_metadata = name_option != Some("no-name")
  let quiet = parsed.contains("quiet")
  let windows = @platform.is_windows()
  let paths = if parsed.operands.is_empty() { ["-"] } else { parsed.operands }
  let mut status = 0
  // GNU gzip labels later stdin members "stdin" after saving a named member.
  let mut stdin_name : Bytes? = None
  for path in paths {
    let label = if path == "-" { "stdin" } else { path }
    try {
      let file = if path == "-" {
        None
      } else {
        Some(@fs.open(path, mode=ReadOnly))
      }
      defer (if file is Some(f) { f.close() })
      if file is Some(f) && f.kind() is Directory {
        if !quiet {
          @stdio.stderr.text.write("gzip: \{path} is a directory -- ignored\n")
        }
        if status == 0 {
          status = 2
        }
        continue
      }
      let input : &@io.BinaryReader = match file {
        Some(f) => (f : &@io.BinaryReader)
        None => (@stdio.stdin : &@io.BinaryReader)
      }
      if decompress {
        if @gzipops.decode_reader(input, @stdio.stdout, test_only) {
          if !quiet {
            @stdio.stderr.text.write(
              "\ngzip: \{label}: decompression OK, trailing garbage ignored\n",
            )
          }
          if status == 0 {
            status = 2
          }
        }
        continue
      }
      let (original_name, seconds) = match file {
        _ if !save_metadata => (None, None)
        Some(f) => {
          stdin_name = Some(b"stdin")
          let time = if f.kind() is Regular {
            Some(f.mtime().sec())
          } else {
            None
          }
          (Some(@utf8.encode(@fsops.basename(path))), time)
        }
        None if windows => {
          if name_option == Some("name") {
            @stdio.stderr.text.write(
              "\{command}: cannot inspect the modification time of standard input on Windows; use -n\n",
            )
            if status == 0 {
              status = 2
            }
            continue
          }
          (stdin_name, None)
        }
        None => (stdin_name, @terminal.regular_stdin_mtime())
      }
      let mtime = match seconds {
        None => 0U
        Some(sec) if sec > 0L && sec <= 4294967295L => sec.to_uint()
        Some(_) => {
          if !quiet {
            @stdio.stderr.text.write(
              "gzip: \{label}: warning: file timestamp out of range for gzip format\n",
            )
          }
          if status == 0 {
            status = 2
          }
          0U
        }
      }
      @gzipops.encode(
        input,
        @stdio.stdout,
        level~,
        original_name?,
        mtime~,
        os_code=if windows { b'\x0b' } else { b'\x03' },
      )
    } catch {
      err => {
        status = 1
        match @stream.transport_cause(err) {
          @gzipops.GzipError(reason) => {
            for line in reason.split("\n") {
              @stdio.stderr.text.write("\ngzip: \{label}: \{line}\n")
            }
            if path == "-" ||
              reason == "unexpected end of file" ||
              (!test_only && reason.has_prefix("invalid compressed data--")) {
              return 1
            }
          }
          cause => {
            let reason = match cause {
              @os_error.OsError(NotFound, ..) => "No such file or directory"
              @os_error.OsError(NotDirectory, ..) => "Not a directory"
              @os_error.OsError(AccessDenied, ..) => "Permission denied"
              cause => cause.to_string()
            }
            @stdio.stderr.text.write("gzip: \{label}: \{reason}\n")
          }
        }
      }
    }
  }
  status
}
