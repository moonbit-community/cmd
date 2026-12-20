///|
async fn encode_input(
  input : &@io.BinaryReader,
  file : @fs.File?,
  label : String,
  stdin_name : Bytes?,
  options : Options,
  windows~ : Bool,
) -> Outcome {
  let { metadata, verbosity, ascii, kept, .. } = options
  let (original_name, seconds) = match file {
    _ if metadata is Omit => (None, None)
    Some(f) => {
      let time = if f.kind() is Regular { Some(f.mtime().sec()) } else { None }
      (Some(@utf8.encode(@fsops.basename(label))), time)
    }
    None if windows => {
      if metadata is Preserve {
        @stdio.stderr.text.write(
          "gzip: cannot inspect the modification time of standard input on Windows; use -n\n",
        )
        return Warning
      }
      (stdin_name, None)
    }
    None => (stdin_name, @terminal.regular_stdin_mtime())
  }
  if verbosity is Verbose && file is Some(_) {
    @stdio.stderr.text.write("\{label}:\t")
  }
  let (mtime, outcome) = match seconds {
    None => (0U, Success)
    Some(sec) if sec > 0L && sec <= 4294967295L => (sec.to_uint(), Success)
    Some(_) => {
      if !(verbosity is Quiet) {
        @stdio.stderr.text.write(
          "gzip: \{label}: warning: file timestamp out of range for gzip format\n",
        )
      }
      (0U, Warning)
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
    level=options.level,
    rsyncable=options.rsyncable,
    original_name?,
    mtime~,
    os_code=if windows { b'\x0b' } else { b'\x03' },
    on_sizes=sizes => {
      if verbosity is Verbose {
        let ending = if file is Some(_) { stdout_action(kept) } else { "\n" }
        @stdio.stderr.text.write(ratio(sizes) + ending)
      }
    },
  )
  outcome
}
