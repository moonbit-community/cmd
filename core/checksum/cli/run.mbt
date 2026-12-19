///|
async fn usage_error(
  command : String,
  message : String,
  trailer~ : Bool = true,
) -> Int32 {
  @stdio.stderr.text.write("\{command}: \{message}\n")
  if trailer {
    @stdio.stderr.text.write("Try '\{command} --help' for more information.\n")
  }
  1
}

///|
async fn run_command(
  fixed : Algorithm?,
  args : ArrayView[String],
  version : String,
) -> Int32 {
  let modern = fixed is None
  let command = fixed.map(a => a.label().to_lower() + "sum").unwrap_or("cksum")
  let (parsed, algorithm, length) = if fixed is Some(fixed) {
    let parsed = @args.parse(args, common_options()) catch {
      CliError(option~, message~, ..) => {
        @stdio.stderr.text.write("\{command}: \{message}: '\{option}'\n")
        return 1
      }
    }
    (parsed, Digest::Fixed(fixed), 0L)
  } else {
    parse_cksum(args) catch {
      CliError(kind~, option~, message~) =>
        return usage_error(
          command,
          message,
          trailer=!(kind is InvalidValue && option == "length"),
        )
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(help_message(command, modern))
    return 0
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("\{command} \{version}\n")
    return 0
  }
  let check = parsed.contains("check")
  let zero = parsed.contains("zero")
  let raw = parsed.contains("raw")
  let base64 = parsed.contains("base64")
  let explicit_algorithm = parsed.contains("algorithm")
  let length_text = parsed.last_value("length")
  if length != 0L && !(algorithm is (Sha2 | Sha3 | Blake2b)) {
    return usage_error(
      command,
      "--length is only supported with --algorithm blake2b, sha2, or sha3",
      trailer=false,
    )
  }
  if algorithm is (Sha2 | Sha3) {
    if length_text is None && !check {
      return usage_error(
        command,
        "--algorithm=\{algorithm.label().to_lower()} requires specifying --length 224, 256, 384, or 512",
        trailer=false,
      )
    }
    if (!check || length_text is Some(_)) &&
      (length > 512L || !algorithm.supports_bits(length.to_int())) {
      @stdio.stderr.text.write(
        "\{command}: invalid length: \{@quoting.locale_word(length_text.unwrap_or(""))}\n",
      )
      return usage_error(
        command,
        "digest length for \{@quoting.locale_word(algorithm.label())} must be 224, 256, 384, or 512",
        trailer=false,
      )
    }
  }
  if algorithm is Blake2b {
    if length > 512L {
      @stdio.stderr.text.write(
        "\{command}: invalid length: \{@quoting.locale_word(length_text.unwrap_or(""))}\n",
      )
      return usage_error(
        command,
        "maximum digest length for \{@quoting.locale_word(algorithm.label())} is 512 bits",
        trailer=false,
      )
    }
    if length % 8L != 0L {
      @stdio.stderr.text.write(
        "\{command}: invalid length: \{@quoting.locale_word(length_text.unwrap_or(""))}\n",
      )
      return usage_error(
        command,
        "length is not a multiple of 8",
        trailer=false,
      )
    }
  }
  if check && explicit_algorithm && algorithm.legacy() {
    return usage_error(
      command,
      "--check is not supported with --algorithm={bsd,sysv,crc,crc32b}",
      trailer=false,
    )
  }
  if base64 && raw {
    return usage_error(command, "--base64 and --raw are mutually exclusive")
  }
  if check && zero {
    return usage_error(
      command, "the --zero option is not supported when verifying checksums",
    )
  }
  let tag_choice = parsed.last_occurrence(["tag", "untagged"])
  let binary_choice = parsed.last_occurrence(["binary", "text"])
  if check && tag_choice == Some("tag") {
    return usage_error(
      command, "the --tag option is meaningless when verifying checksums",
    )
  }
  if check && binary_choice is Some(_) {
    return usage_error(
      command, "the --binary and --text options are meaningless when verifying checksums",
    )
  }
  let mode = parsed.last_occurrence(["quiet", "status", "warn"])
  if !check {
    let invalid = if parsed.contains("ignore-missing") {
      Some("ignore-missing")
    } else if mode is Some(_) {
      mode
    } else if parsed.contains("strict") {
      Some("strict")
    } else {
      None
    }
    if invalid is Some(name) {
      return usage_error(
        command,
        "the --\{name} option is meaningful only when verifying checksums",
      )
    }
  }
  let tagged = tag_choice == Some("tag") || (modern && tag_choice is None)
  if tagged && binary_choice == Some("text") {
    return usage_error(
      command,
      if modern {
        "--text mode is only supported with --untagged"
      } else {
        "--tag does not support --text mode"
      },
    )
  }
  if raw && parsed.operands.length() > 1 {
    return usage_error(
      command,
      "the --raw option is not supported with multiple files",
      trailer=false,
    )
  }
  let implicit = parsed.operands.is_empty()
  let sources = if implicit { ["-"] } else { parsed.operands }
  if check {
    let kind : ManifestKind = if !modern {
      FixedSum
    } else if !explicit_algorithm {
      TaggedOnly
    } else {
      Explicit
    }
    let options : CheckOptions = {
      command,
      format: ManifestFormat::new(kind, algorithm),
      report: match mode {
        Some("quiet") => Quiet
        Some("status") => Status
        Some("warn") => Warn
        _ => Normal
      },
      strict: parsed.contains("strict"),
      ignore_missing: parsed.contains("ignore-missing"),
    }
    return check_manifests(sources, options)
  }
  let spec : DigestSpec = {
    algorithm,
    bits: if length == 0L {
      algorithm.default_bits()
    } else {
      length.to_int()
    },
  }
  let style : RecordStyle = if algorithm.legacy() {
    Legacy(implicit_stdin=implicit)
  } else if tagged {
    Tagged
  } else {
    Untagged(
      binary=match binary_choice {
        Some(choice) => choice == "binary"
        None => @platform.is_windows()
      },
    )
  }
  let mut status = 0
  let mut debug = parsed.contains("debug")
  async fn report_backend() {
    if debug && algorithm is Crc {
      @stdio.stderr.text.write("cksum: using software CRC lookup table\n")
      debug = false
    } else if debug && algorithm is Crc32b {
      @stdio.stderr.text.write(
        "cksum: using slicing-by-8 CRC32B software support\n",
      )
    }
  }
  for source in sources {
    let (digest, count) = digest_source(spec, source, on_open=report_backend) catch {
      error => {
        @stdio.stderr.text.write(
          "\{command}: \{@quoting.shell_name(source)}: \{error_message(error)}\n",
        )
        status = 1
        continue
      }
    }
    if raw {
      @stdio.stdout.write(digest)
    } else {
      @stdio.stdout.text.write(
        output_record(spec, digest, count, source, style, zero~, base64~),
      )
    }
  }
  status
}

///|
/// Run a fixed-algorithm checksum command. The executable supplies its version.
pub async fn run(
  algorithm : Algorithm,
  args : ArrayView[String],
  version : String,
) -> Int32 {
  run_command(Some(algorithm), args, version)
}

///|
/// Run cksum with legacy checksums or explicitly selected modern digests.
pub async fn run_cksum(args : ArrayView[String], version : String) -> Int32 {
  run_command(None, args, version)
}
