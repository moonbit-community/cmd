///|
fn stops_stream(reason : String) -> Bool {
  reason
  is ("unexpected end of file" | "corrupted input -- file name too large")
}

///|
priv suberror RejectedHeader {
  RejectedHeader
}

///|
async fn decode_input(
  input : &@io.BinaryReader,
  output : &@io.BinaryWriter,
  file : @fs.File?,
  label : String,
  ending : String?,
  listing : Listing?,
  options : Options,
  windows~ : Bool,
) -> Outcome {
  let { verbosity, force, kept, .. } = options
  let restore_name = options.metadata is Preserve
  let test_only = options.action.test_only()
  let verbose = verbosity is Verbose
  let mut name = b"stdout"
  let mut prefix_length = 0
  if listing is Some(list) {
    list.overhead = 0L
    if file is Some(f) {
      name = list_name(label, ending)
      if verbose && f.kind() is Regular {
        list.timestamp = f.mtime().sec()
      }
    } else if verbose &&
      !windows &&
      @terminal.regular_stdin_mtime() is Some(time) {
      list.timestamp = time
    }
    if restore_name {
      prefix_length = basename_start(name, windows)
    }
  }
  let name_limit = if listing is Some(_) && restore_name {
    Some(1023 - prefix_length)
  } else {
    None
  }
  let mut first = true
  let mut header_error = false
  let report = @gzipops.decode_report(
    input,
    output,
    test_only~,
    name_limit?,
    handling=if force == 0 {
      GzipOnly
    } else if listing is Some(_) {
      ForceList
    } else {
      ForceStream
    },
    on_issue=issue => {
      let diagnostic = match issue {
        UnknownMethod(code) =>
          ": unknown method " + code.to_int().to_string() + " -- not supported"
        Encrypted => " is encrypted -- not supported"
        ReservedFlags(flags) =>
          " has flags 0x" +
          flags.to_int().to_string(radix=16) +
          " -- not supported"
        HeaderCrc(stored~, computed~) =>
          ": header checksum 0x" +
          stored.to_string(radix=16).pad_start(4, '0') +
          " != computed checksum 0x" +
          computed.to_string(radix=16).pad_start(4, '0')
      }
      @stdio.stderr.text.write("gzip: " + label + diagnostic + "\n")
      header_error = true
      if force < 2 || issue is (UnknownMethod(_) | Encrypted) {
        raise RejectedHeader
      }
    },
    on_extra=length => {
      if verbose {
        @stdio.stderr.text.write(
          "gzip: \{label}: extra field of \{length} bytes ignored\n",
        )
      }
    },
    on_header=header => {
      if listing is Some(list) {
        // gzip 1.14 uses the first header's offset within its 256 KiB input buffer.
        list.overhead = if first {
          (header.length - 1L) % 262144L + 9L
        } else {
          0L
        }
        if restore_name {
          if header.mtime != 0U {
            list.timestamp = header.mtime.to_int64()
          }
          if header.original_name is Some(stored) {
            name = name[:prefix_length].to_owned() +
              stored[basename_start(stored, windows):].to_owned()
          }
        }
      } else if first && verbose && file is Some(_) {
        @stdio.stderr.text.write("\{label}:\t")
      }
      first = false
    },
  ) catch {
    RejectedHeader as err => {
      if first && file is None {
        raise err
      }
      return Failed
    }
    @gzipops.GzipError(reason) as error => {
      if !first &&
        file is Some(_) &&
        listing is Some(list) &&
        !stops_stream(reason) {
        list.totals()
      }
      raise error
    }
    error => raise error
  }
  if first && verbose && listing is None && file is Some(_) {
    @stdio.stderr.text.write("\{label}:\t")
  }
  let warning = report.tail is Garbage || (verbose && report.tail is Zeros)
  if warning && !(verbosity is Quiet) {
    let kind = if report.tail is Zeros { "zero bytes" } else { "garbage" }
    @stdio.stderr.text.write(
      "\ngzip: \{label}: decompression OK, trailing \{kind} ignored\n",
    )
  }
  if listing is Some(list) {
    if report.tail is End {
      list.row(report, name)
    } else {
      list.overhead = 0L
      if file is Some(_) {
        list.totals()
      }
    }
  } else if verbose && (file is Some(_) || report.tail is End) {
    if test_only {
      @stdio.stderr.text.write(" OK\n")
    } else if file is Some(_) {
      @stdio.stderr.text.write(ratio(report.sizes) + stdout_action(kept))
    }
  }
  if header_error {
    Failed
  } else if warning {
    Warning
  } else {
    Success
  }
}
