///|
priv enum Report {
  Normal
  Quiet
  Status
  Warn
}

///|
priv struct CheckOptions {
  command : String
  format : ManifestFormat
  report : Report
  strict : Bool
  ignore_missing : Bool
}

///|
priv enum Verification {
  NoRecords
  NoMatch
  Verified
}

///|
priv struct CheckSummary {
  mut verification : Verification
  mut mismatched : Int32
  mut unreadable : Int32
  mut malformed : Int32
}

///|
async fn check_reader(
  reader : &@io.BinaryReader,
  path : String,
  options : CheckOptions,
) -> Bool {
  let scanner = @stream.LineScanner::from_binary(reader)
  let summary : CheckSummary = {
    verification: NoRecords,
    mismatched: 0,
    unreadable: 0,
    malformed: 0,
  }
  let command = options.command
  let manifest = manifest_name(path)
  let status = options.report is Status
  let mut line_number = 0
  while scanner.next() is Some(raw) {
    line_number += 1
    let bytes = raw.data[:]
    if bytes.is_empty() || bytes[0] == b'#' || bytes == b"\r" {
      continue
    }
    // A lossy decode could verify an unrelated file containing U+FFFD.
    let parsed = try {
      let text = @utf8.decode(
        bytes.strip_suffix(b"\r").unwrap_or(bytes),
        ignore_bom=false,
      )
      options.format.parse(text[:])
    } catch {
      _ => None
    }
    let record = match parsed {
      Some(record) if !(path == "-" && record.name == "-") => record
      _ => {
        summary.malformed += 1
        if options.report is Warn {
          let label = options.format.spec.algorithm.label()
          @stdio.stderr.text.write(
            "\{command}: \{manifest}: \{line_number}: improperly formatted \{label} checksum line\n",
          )
        }
        continue
      }
    }
    if summary.verification is NoRecords {
      summary.verification = NoMatch
    }
    let (actual, _) = digest_source(record.spec, record.name) catch {
      @os_error.OsError(NotFound, ..) if options.ignore_missing &&
        record.name != "-" => continue
      error => {
        let name = @quoting.shell_name(record.name)
        @stdio.stderr.text.write(
          "\{command}: \{name}: \{error_message(error)}\n",
        )
        if !status {
          @stdio.stdout.text.write("\{name}: FAILED open or read\n")
        }
        summary.unreadable += 1
        continue
      }
    }
    if record.expected.matches(actual) {
      summary.verification = Verified
      if options.report is (Normal | Warn) {
        @stdio.stdout.text.write("\{@quoting.shell_name(record.name)}: OK\n")
      }
    } else {
      summary.mismatched += 1
      if !status {
        @stdio.stdout.text.write(
          "\{@quoting.shell_name(record.name)}: FAILED\n",
        )
      }
    }
  }
  summary.report(options, manifest)
}

///|
async fn CheckSummary::report(
  summary : CheckSummary,
  options : CheckOptions,
  manifest : String,
) -> Bool {
  let command = options.command
  if summary.verification is NoRecords {
    @stdio.stderr.text.write(
      "\{command}: \{manifest}: no properly formatted checksum lines found\n",
    )
  } else if !(options.report is Status) {
    if summary.malformed > 0 {
      let noun = if summary.malformed == 1 { "line is" } else { "lines are" }
      @stdio.stderr.text.write(
        "\{command}: WARNING: \{summary.malformed} \{noun} improperly formatted\n",
      )
    }
    if summary.unreadable > 0 {
      let noun = if summary.unreadable == 1 {
        "file could"
      } else {
        "files could"
      }
      @stdio.stderr.text.write(
        "\{command}: WARNING: \{summary.unreadable} listed \{noun} not be read\n",
      )
    }
    if summary.mismatched > 0 {
      let noun = if summary.mismatched == 1 {
        "checksum did"
      } else {
        "checksums did"
      }
      @stdio.stderr.text.write(
        "\{command}: WARNING: \{summary.mismatched} computed \{noun} NOT match\n",
      )
    }
    if options.ignore_missing && summary.verification is NoMatch {
      @stdio.stderr.text.write(
        "\{command}: \{manifest}: no file was verified\n",
      )
    }
  }
  summary.verification is Verified &&
  summary.mismatched == 0 &&
  summary.unreadable == 0 &&
  (!options.strict || summary.malformed == 0)
}

///|
fn manifest_name(path : String) -> String {
  let name = if path == "-" { "standard input" } else { path }
  @quoting.shell_name(name)
}

///|
async fn check_manifests(
  sources : Array[String],
  options : CheckOptions,
) -> Int32 {
  let mut status = 0
  for source in sources {
    let success = check_manifest(source, options) catch {
      error => {
        @stdio.stderr.text.write(
          "\{options.command}: \{manifest_name(source)}: \{error_message(error)}\n",
        )
        false
      }
    }
    if !success {
      status = 1
    }
  }
  status
}

///|
async fn check_manifest(path : String, options : CheckOptions) -> Bool {
  if path == "-" {
    return check_reader(@stdio.stdin, path, options)
  }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  if file.kind() is Directory {
    raise DigestError("read error")
  }
  check_reader(file, path, options)
}
