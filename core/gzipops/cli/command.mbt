///|
let gzip_levels : Array[String] = [
  "fast", "2", "3", "4", "5", "6", "7", "8", "best",
]

///|
fn gzip_level(parsed : @args.ParsedArgs) -> Int32 {
  for i = parsed.order.length() - 1; i >= 0; i = i - 1 {
    if gzip_levels.search(parsed.order[i]) is Some(index) {
      return index + 1
    }
  }
  6
}

///|
pub async fn run(
  command : String,
  args : ArrayView[String],
  version : String,
) -> Int32 {
  let occurrences : Map[String, Array[String?]] = Map([])
  let order = []
  let mut suffix = ".gz"
  fn record(option : String, value : String?) {
    order.push(option)
    occurrences.get_or_init(option, () => []).push(value)
  }
  let posix = @env.get_env_var("POSIXLY_CORRECT") is Some(_)
  let specs = compression_options()
  // The pinned build recognizes -Z even though it cannot create LZW data.
  specs.push(@args.flag("lzw", short='Z'))
  let operands = try {
    if @env.get_env_var("GZIP") is Some(defaults) && !defaults.is_empty() {
      let words = defaults
        .replace_all(old="\t", new=" ")
        .split(" ")
        .filter(word => !word.is_empty())
        .map(word => word.to_owned())
        .collect()
      ignore(
        @args.scan_gnu_options(words[:], specs, posix~, ignore_invalid=true, (
          option,
          value,
        ) => {
          if gzip_levels.contains(option) ||
            option == "synchronous" ||
            option == "rsyncable" {
            record(option, value)
          }
          false
        }),
      )
    }
    @args.scan_gnu_options(args, specs, posix~, (option, value) => {
      if option == "bits" &&
        value is Some(bits) &&
        bits.iter().any(c => c < '0' || c > '9') {
        raise @args.CliError(
          kind=InvalidValue,
          option="bits",
          message="-b operand is not an integer",
        )
      }
      record(option, value)
      if option == "suffix" && value is Some(s) {
        suffix = s
      }
      option == "help" ||
      option == "version" ||
      option == "license" ||
      option == "lzw" ||
      (option == "suffix" && suffix.contains("/"))
    })
  } catch {
    @args.CliError(message~, ..) => {
      @stdio.stderr.text.write(
        "gzip: " + message + "\nTry `gzip --help' for more information.\n",
      )
      return 1
    }
  }
  match order.last() {
    Some("help") => {
      @stdio.stdout.text.write(help(command))
      return 0
    }
    Some("version") => {
      @stdio.stdout.text.write("\{command} \{version}\n")
      return 0
    }
    Some("license") => {
      @stdio.stdout.text.write(reference_license + "\n")
      return 0
    }
    Some("lzw") => {
      @stdio.stderr.text.write(
        "gzip: -Z not supported in this version\nTry `gzip --help' for more information.\n",
      )
      return 1
    }
    Some("suffix") if suffix.contains("/") => {
      @stdio.stderr.text.write("gzip: suffix contains '/'\n")
      return 1
    }
    _ => ()
  }
  let parsed : @args.ParsedArgs = { occurrences, operands, order, }
  let level = gzip_level(parsed)
  let synchronous = parsed.contains("synchronous")
  let rsyncable = parsed.contains("rsyncable")
  let verbosity : Verbosity = match
    parsed.last_occurrence(["quiet", "verbose"]) {
    Some("quiet") => Quiet
    Some("verbose") => Verbose
    _ => Normal
  }
  let quiet = verbosity is Quiet
  let windows = @platform.is_windows()
  let ascii = parsed.contains("ascii")
  if ascii && !windows && !quiet {
    @stdio.stderr.text.write("gzip: option --ascii ignored on this system\n")
  }
  if suffix.is_empty() || @utf8.encode(suffix).length() > 30 {
    @stdio.stderr.text.write("gzip: invalid suffix '\{suffix}'\n")
    return 1
  }
  let kept = parsed.contains("keep")
  let force = parsed.occurrences.get("force").unwrap_or([]).length()
  let listing = if parsed.contains("list") {
    Some(Listing::new(verbosity))
  } else {
    None
  }
  let test_only = parsed.contains("test") || listing is Some(_)
  let decompress = command != "gzip" ||
    parsed.contains("decompress") ||
    test_only
  let recursive = parsed.contains("recursive")
  let in_place = !test_only && command != "zcat" && !parsed.contains("stdout")
  if in_place && !recursive && parsed.operands.any(path => path != "-") {
    report_named_output(command, kept)
    return 2
  }
  if synchronous && windows {
    @stdio.stderr.text.write(
      "\{command}: cannot synchronize inherited standard output on Windows\n",
    )
    return 2
  }
  let name_option = parsed.last_occurrence(["name", "no-name"])
  let save_metadata = name_option != Some("no-name")
  let output : &@io.BinaryWriter = if windows &&
    ascii &&
    decompress &&
    !test_only {
    (
      WindowsTextOutput::{
        sink: @stdio.stdout,
        controller: @io.BinaryWriterController(),
      } : &@io.BinaryWriter)
  } else {
    @stdio.stdout
  }
  let paths : Array[InputPath] = if parsed.operands.is_empty() {
    [Operand("-")]
  } else {
    parsed.operands.rev_iter().map(name => Operand(name)).collect()
  }
  let mut status = 0
  // GNU gzip labels later stdin members "stdin" after saving a named member.
  let mut stdin_name : Bytes? = None
  while paths.pop() is Some(next) {
    let mut label = "stdin"
    try {
      let path = next.path(windows)
      let file = if path == "-" {
        None
      } else {
        let (name, file) = open_input(path, decompress, suffix)
        label = name
        Some(file)
      }
      if file is Some(f) && f.kind() is Directory {
        if recursive {
          let dir = f.as_dir()
          defer dir.close()
          for name in dir.read_all().rev_iter() {
            paths.push(Entry(path, name))
          }
        } else {
          f.close()
          if !quiet {
            @stdio.stderr.text.write(
              "gzip: \{label} is a directory -- ignored\n",
            )
          }
          if status == 0 {
            status = 2
          }
        }
        continue
      }
      defer (if file is Some(f) { f.close() })
      let ending = if file is Some(_) && (listing is Some(_) || recursive) {
        compression_suffix(label, suffix)
      } else {
        None
      }
      if recursive && file is Some(_) && (test_only || in_place) {
        if (ending is Some(_)) != decompress {
          if verbosity is Verbose {
            if decompress {
              @stdio.stderr.text.write(
                "gzip: \{label}: unknown suffix -- ignored\n",
              )
              if status == 0 {
                status = 2
              }
            } else if ending is Some(s) {
              let original = label[label.length() - s.length():]
              @stdio.stderr.text.write(
                "gzip: \{label} already has \{original} suffix -- unchanged\n",
              )
            }
          }
          continue
        }
        if in_place {
          report_named_output(command, kept)
          return 2
        }
      }
      let input : &@io.BinaryReader = match file {
        Some(f) => (f : &@io.BinaryReader)
        None => (@stdio.stdin : &@io.BinaryReader)
      }
      if decompress {
        let result = decode_input(
          input,
          output,
          file,
          label,
          ending,
          listing,
          verbosity,
          test_only~,
          kept~,
          restore_name=name_option == Some("name"),
          windows~,
          force~,
        )
        if result == 1 || status == 0 {
          status = result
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
      if verbosity is Verbose && file is Some(_) {
        @stdio.stderr.text.write("\{label}:\t")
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
      let translated = if windows && ascii {
        Some(@io.MemoryReader(writer => read_windows_text(input, writer)))
      } else {
        None
      }
      defer (if translated is Some(reader) { reader.close() })
      @gzipops.encode(
        match translated {
          Some(reader) => (reader : &@io.BinaryReader)
          None => input
        },
        @stdio.stdout,
        level~,
        rsyncable~,
        original_name?,
        mtime~,
        os_code=if windows { b'\x0b' } else { b'\x03' },
        on_sizes=sizes => {
          if verbosity is Verbose {
            let ending = if file is Some(_) {
              stdout_action(kept)
            } else {
              "\n"
            }
            @stdio.stderr.text.write(ratio(sizes) + ending)
          }
        },
      )
    } catch {
      err => {
        status = 1
        match @stream.transport_cause(err) {
          RejectedHeader => return 1
          InputError(message) => @stdio.stderr.text.write("gzip: \{message}\n")
          @gzipops.GzipError(reason) => {
            for line in reason.split("\n") {
              @stdio.stderr.text.write("\ngzip: \{label}: \{line}\n")
            }
            if (
                next is Operand("-") &&
                !(test_only && reason.has_prefix("invalid compressed data--"))
              ) ||
              reason == "unexpected end of file" ||
              reason == "corrupted input -- file name too large" ||
              (!test_only && reason.has_prefix("invalid compressed data--")) {
              return 1
            }
          }
          cause => {
            let reason = io_reason(cause)
            @stdio.stderr.text.write("gzip: \{label}: \{reason}\n")
          }
        }
      }
    }
  }
  if !quiet && parsed.operands.length() > 1 && listing is Some(list) {
    list.totals()
  }
  if synchronous {
    @terminal.sync_stdout() catch {
      err => {
        @stdio.stderr.text.write("gzip: stdout: " + io_reason(err) + "\n")
        return 1
      }
    }
  }
  status
}
