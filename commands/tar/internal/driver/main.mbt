///|
fn parse_args(
  args : ArrayView[String],
) -> (@cli.ParsedArgs, Array[Int32]) raise {
  let specs = option_specs()
  let tokens = if args is [first, ..] &&
    !first.is_empty() &&
    !first.has_prefix("-") {
    let expanded : Array[String] = []
    let mut next = 1
    for letter in first {
      expanded.push("-" + letter.to_string())
      if specs.any(spec => spec.short == Some(letter) && spec.takes_value) {
        guard args.get(next) is Some(arg) else {
          raise TarUsage(
            "Old option '" + letter.to_string() + "' requires an argument.",
          )
        }
        expanded.push(arg)
        next += 1
      }
    }
    expanded.append(args[next:])
    expanded[:]
  } else {
    args
  }
  let positions = []
  let order = []
  let occurrences : Map[String, Array[String?]] = Map([])
  let operands = @cli.scan_gnu_options(
    tokens,
    specs,
    posix=false,
    on_operand=_ => positions.push(order.length()),
    (name, value) => {
      order.push(name)
      occurrences.get_or_init(name, () => []).push(value)
      name is ("help" | "version")
    },
  ) catch {
    @cli.CliError(message~, ..) => {
      // A fatal value in the consumed prefix precedes a later syntax error.
      ignore(archive_options({ order, occurrences, operands: [], }))
      raise TarSyntax(message)
    }
  }
  ({ order, occurrences, operands, }, positions)
}

///|
async fn tar(args : ArrayView[String]) -> Unit {
  let (parsed, positions) = parse_args(args)
  let settings = archive_options(parsed)
  for option in parsed.order {
    match option {
      "help" => {
        @stdio.stdout.text.write(metadata_help())
        return
      }
      "version" => {
        @stdio.stdout.text.write("tar \{MODULE_VERSION}\n")
        return
      }
      _ => ()
    }
  }
  let { strip, occurrence, quoting, .. } = settings
  let record_size = settings.record_bytes()
  guard parsed.last_value("file") is Some(path) else {
    raise @archivefs.ArchiveError("missing -f ARCHIVE")
  }
  let modes = ["create", "list", "extract"].filter(name => parsed.contains(name))
  guard modes is [mode] else {
    raise @archivefs.ArchiveError("choose one of -c, -t or -x")
  }
  if parsed.contains("to-stdout") && mode != "extract" {
    raise @archivefs.ArchiveError("-O requires -x")
  }
  let utc = parsed.contains("utc")
  let verbosity = if utc {
    2
  } else {
    parsed.occurrences.get("verbose").unwrap_or([]).length() +
    (if mode == "list" { 1 } else { 0 })
  }
  let block_numbers = parsed.contains("block-number")
  let zone = if verbosity >= 2 { Some(@time_zone.load(utc~)) } else { None }
  let numeric_owner = parsed.contains("numeric-owner")
  let full_time = parsed.contains("full-time")
  if parsed.contains("skip-old-files") && parsed.contains("keep-old-files") {
    raise @archivefs.ArchiveError(
      "--skip-old-files and --keep-old-files cannot be used together",
    )
  }
  let start = parsed.last_value("starting-file")
  let same_order = parsed.contains("same-order")
  let has_operands = !parsed.operands.is_empty() || parsed.contains("add-file")
  if occurrence != 0UL && !has_operands {
    raise TarUsage("--occurrence is meaningless without a file list")
  }
  if mode == "create" {
    let conflict = if occurrence != 0UL {
      Some("--occurrence")
    } else if start is Some(_) {
      Some("--starting-file")
    } else if same_order {
      Some("--same-order")
    } else {
      None
    }
    if conflict is Some(option) {
      raise TarUsage("'" + option + "' cannot be used with '-c'")
    }
    if !has_operands {
      raise TarUsage("Cowardly refusing to create an empty archive")
    }
  }
  let index = match parsed.last_value("index-file") {
    Some(path) =>
      Some(
        @fs.open(
          path,
          mode=WriteOnly,
          create_mode=CreateOrTruncate,
          permission=0o666,
        ),
      ) catch {
        @os_error.OsError(kind, ..) as error => {
          let reason = match kind {
            NotFound => "No such file or directory"
            NotDirectory => "Not a directory"
            AccessDenied => "Permission denied"
            _ => error.to_string()
          }
          raise TarBytes(
            quoting.name(@utf8.encode(path), colon=true) +
            @utf8.encode(
              ": Cannot open: " +
              reason +
              "\ntar: Error is not recoverable: exiting now",
            ),
          )
        }
        error => raise error
      }
    None => None
  }
  defer (if index is Some(file) { file.close() })
  let listing : &@io.BinaryWriter = match index {
    Some(file) => (file : &@io.BinaryWriter)
    None if (mode == "create" && path == "-") ||
      (mode == "extract" && parsed.contains("to-stdout")) =>
      (@stdio.stderr : &@io.BinaryWriter)
    None => (@stdio.stdout : &@io.BinaryWriter)
  }
  let members = member_options(
    parsed,
    positions,
    create=mode == "create",
    quoting~,
  )
  if mode != "create" &&
    members.fatal is Some(message) &&
    (!same_order || members.names.is_empty()) {
    raise TarBytes(message)
  }
  if mode == "create" {
    let paths = members.names.map(operand => {
      @utf8.decode(operand.name, ignore_bom=false) catch {
        _ =>
          raise TarBytes(
            quoting.name(operand.name, colon=true) +
            b": non-UTF-8 filenames require a byte-path filesystem API",
          )
      }
    })
    let errors : Array[(Int32, Bytes)] = []
    let collected = @archivefs.collect(
      paths,
      recursive=members.options.recursive,
      preserve_names=true,
      directory_for_operand=i => {
        members.directories.0[members.names[i].directory].resolved.unwrap()
      },
      order_children=children => settings.order.apply(children),
      missing=(position, name, kind) => {
        let before = if name.is_empty() {
          "tar: Substituting `.' for empty member name\n"
        } else {
          ""
        }
        let reason = if kind == NotDirectory {
          "Not a directory"
        } else {
          "No such file or directory"
        }
        errors.push(
          (
            position,
            @utf8.encode(before + "tar: ") +
            quoting.name(@utf8.encode(name), colon=true) +
            @utf8.encode(": Cannot stat: " + reason + "\n"),
          ),
        )
      },
      for_operand=i => {
        let operand = members.names[i]
        let exclude = if operand.exclusions == 0 {
          None
        } else {
          let active = members.rules[:operand.exclusions]
          Some(path => @ustar.excluded(active, path))
        }
        { recursive: operand.options.recursive, exclude, }
      },
    )
    let image = @ustar.write(collected, record_size~)
    let output = if members.fatal is Some(_) {
      image.bytes[:image.flushed_length]
    } else {
      image.bytes[:]
    }
    let archive = if parsed.contains("gzip") {
      @gzip.compress(output)[:]
    } else {
      output
    }
    guard archive.length() <= @archivefs.MAX_BYTES else {
      raise @archivefs.ArchiveError("archive size limit exceeded")
    }
    @archivefs.write_archive(path, archive)
    if verbosity > 0 || !errors.is_empty() {
      let headers = if verbosity > 0 && (zone is Some(_) || block_numbers) {
        @ustar.read(image.bytes)
      } else {
        []
      }
      let mut pending = 0
      for i in 0..<=collected.length() {
        while errors.get(pending) is Some((position, message)) && position == i {
          @stdio.stderr.write(message)
          pending += 1
        }
        guard verbosity > 0 && collected.get(i) is Some(item) else { continue }
        let display = quoting.name(@utf8.encode(item.name))
        let line = if zone is Some(zone) {
          headers[i].describe(
            zone,
            numeric_owner~,
            full_time~,
            display_name=display,
            quote_target=raw => quoting.name(raw),
          )
        } else {
          display
        }
        let prefix = if block_numbers {
          "block \{headers[i].header_block}: "
        } else {
          ""
        }
        listing.write(@utf8.encode(prefix) + line + b"\n")
      }
    }
    if members.fatal is Some(message) {
      raise TarBytes(message)
    }
    if !members.trailing.is_empty() {
      @stdio.stderr.text.write(
        "tar: The following options were used after non-option arguments.  These options are positional and affect only arguments that follow them.  Please, rearrange them properly.\n",
      )
      for option in members.trailing {
        @stdio.stderr.text.write("tar: " + option + " has no effect\n")
      }
    }
    if !errors.is_empty() || !members.trailing.is_empty() {
      raise @archivefs.ArchiveError(
        "Exiting with failure status due to previous errors",
      )
    }
    return
  }
  let input = @archivefs.read_archive(path)
  let explicit_gzip = parsed.contains("gzip")
  let gzip_header = input.has_prefix(b"\x1f\x8b")
  if path == "-" && gzip_header && !explicit_gzip {
    raise @archivefs.ArchiveError(
      "Archive is compressed. Use -z option\ntar: Error is not recoverable: exiting now",
    )
  }
  if input.is_empty() && !explicit_gzip {
    raise @archivefs.ArchiveError(
      "This does not look like a tar archive\ntar: Exiting with failure status due to previous errors",
    )
  }
  let bytes = if explicit_gzip || gzip_header {
    @gzip.decompress(input, max_output_bytes=@archivefs.MAX_BYTES)
  } else {
    input
  }
  let selection = @ustar.Selection::new(
    members.names,
    occurrence~,
    options=members.options,
    rules=members.rules,
    same_order~,
    start?,
    last_directory=members.directories.0.length() - 1,
  )
  let records : Array[@ustar.Record] = []
  @ustar.scan(
    bytes,
    ignore_zeros=parsed.contains("ignore-zeros"),
    selection~,
    validate_tail=mode == "extract" && !parsed.contains("to-stdout"),
    block_numbers~,
    omitted_dirs=parsed.contains("show-omitted-dirs"),
    record => records.push(record),
  )
  let show_transformed = parsed.contains("show-transformed-names")
  let targets = []
  let disk = mode == "extract" && !parsed.contains("to-stdout")
  if disk {
    let plan = @archivefs.ExtractionPlan::new(
      skip_existing=parsed.contains("skip-old-files"),
    )
    let mut directory = 0
    for record in records {
      match record {
        ChangeDirectory(index) => directory = index
        Selected(entry) => {
          let name = entry.strip_name(strip)
          if !name.is_empty() {
            let prefix = members.directories.0[directory].destination
            let target = plan.add(
              { name, content: entry.content, },
              directory=prefix,
            )
            targets.push(target.unwrap())
          }
        }
        _ => ()
      }
    }
  }
  let output = targets.iter()
  let mut root = "."
  for record in records {
    let entry = match record {
      Selected(entry) => entry
      ChangeDirectory(index) => {
        root = members.directories.open(index, quoting)
        continue
      }
      ZeroBlock(block) => {
        listing.write(@utf8.encode("block \{block}: ** Block of NULs **\n"))
        continue
      }
      EndOfFile(block) => {
        listing.write(@utf8.encode("block \{block}: ** End of File **\n"))
        continue
      }
      OmittedDirectory(name) => {
        let path = quoting.name(
          @utf8.encode(name.trim_end(chars="/")),
          colon=true,
        )
        @stdio.stderr.write(b"tar: " + path + b": Omitting\n")
        continue
      }
    }
    let stripped = entry.strip_name(strip)
    if mode == "extract" && stripped.is_empty() {
      continue
    }
    if verbosity > 0 {
      let display = if show_transformed && entry.name.has_suffix("/") {
        quoting.name(@utf8.encode(stripped.trim_end(chars="/"))) + b"/"
      } else {
        quoting.name(
          @utf8.encode(if show_transformed { stripped } else { entry.name }),
        )
      }
      let line = match zone {
        Some(zone) =>
          entry.describe(
            zone,
            numeric_owner~,
            full_time~,
            display_name=display,
            quote_target=raw => quoting.name(raw),
          )
        None => display
      }
      let prefix = if block_numbers {
        let block = entry.header_block + (if mode == "extract" { 1 } else { 0 })
        "block \{block}: "
      } else {
        ""
      }
      listing.write(@utf8.encode(prefix) + line + b"\n")
    }
    if mode == "extract" {
      if parsed.contains("to-stdout") {
        match entry.content {
          Regular(payload) => @stdio.stdout.write(payload)
          Directory | HardLink(_) | Special => ()
        }
      } else {
        output.next().unwrap().write(root)
      }
    }
  }
  let missing = selection.missing()
  let mut missing_names = false
  for item in missing {
    let (name, warn, reason) = match item {
      ChangeDirectory(index) => {
        ignore(members.directories.open(index, quoting, pending=true))
        continue
      }
      NotFound(name, warn~) => (name, warn, ": Not found in archive\n")
      MissingOccurrence(name, warn~) =>
        (name, warn, ": Required occurrence not found in archive\n")
    }
    missing_names = true
    if warn && looks_like_pattern(name) {
      @stdio.stderr.text.write(
        "tar: Pattern matching characters used in file names\ntar: Use --wildcards to enable pattern matching, or --no-wildcards to suppress this warning\n",
      )
    }
    @stdio.stderr.write(
      b"tar: " + quoting.name(name, colon=true) + @utf8.encode(reason),
    )
  }
  if members.fatal is Some(message) {
    raise TarBytes(message)
  }
  if missing_names {
    raise @archivefs.ArchiveError(
      "Exiting with failure status due to previous errors",
    )
  }
}

///|
pub async fn run_main() -> Unit {
  let err = try tar(@env.args()[1:]) catch {
    TarBytes(message) => {
      @stdio.stderr.write(b"tar: " + message + b"\n")
      @env.exit(2)
      return
    }
    TarUsage(msg) =>
      msg + "\nTry 'tar --help' or 'tar --usage' for more information."
    TarSyntax(msg) => {
      @stdio.stderr.text.write(
        "tar: " +
        msg +
        "\nTry 'tar --help' or 'tar --usage' for more information.\n",
      )
      @env.exit(64)
      return
    }
    @archivefs.ArchiveError(msg) => msg
    @cli.CliError(option~, message~, ..) => message + ": " + option
    error => error.to_string()
  } noraise {
    _ => return
  }
  @stdio.stderr.text.write("tar: " + err + "\n")
  @env.exit(2)
}
