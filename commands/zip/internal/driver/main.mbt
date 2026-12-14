///|
async fn zip(args : ArrayView[String]) -> Unit {
  let parsed = zip_arguments(args)
  if parsed.contains("help") || parsed.contains("more-help") {
    @stdio.stdout.text.write(metadata_help())
    if parsed.contains("more-help") {
      @stdio.stdout.text.write(
        "\nDates use yyyy-mm-dd or mmddyyyy in local time. The -t date is inclusive\nand the -tt date is exclusive. Use -sf to preview the selected paths.\n\nUse -l to insert CR before every LF in text input. Use -ll to reverse\nCRLF and remove a final control-Z. The last conversion option wins.\n\nWith -c, supply one line per member. With -z, finish the archive comment\nwith a line containing only a period. Supply entry comments first.\n",
      )
    }
    return
  }
  let verbosity = parsed.last_occurrence(["quiet", "verbose"])
  let quiet = verbosity == Some("quiet")
  let verbose = verbosity == Some("verbose")
  if parsed.contains("version") || (verbose && parsed.operands.is_empty()) {
    @stdio.stdout.text.write("zip \{MODULE_VERSION}\n")
    return
  }
  let dates : @inputs.DateRange? = if parsed.contains("from-date") ||
    parsed.contains("before-date") {
    let mut first = 0
    let mut before = 65536
    for value in parsed.values("from-date") {
      first = date_bound(value, "t")
    }
    for value in parsed.values("before-date") {
      before = date_bound(value, "tt")
    }
    Some({ first, before, zone: @time_zone.load(fallback_utc=true), })
  } else {
    None
  }
  guard parsed.operands is [archive, .. named] else {
    if parsed.contains("names-stdin") {
      @stdio.stderr.text.write(
        "\nzip error: Invalid command arguments (can't use - and -@ together)\n",
      )
      @env.exit(16)
    }
    raise @archivefs.ArchiveError("expected ARCHIVE FILE...")
  }
  let name = if archive != "-" &&
    !archive.split("/").last().unwrap().contains(".") {
    archive + ".zip"
  } else {
    archive
  }
  let kind = parsed
    .last_value("compression-method")
    .unwrap_or("deflate")
    .to_lower()
  let compression : Method = if !kind.is_empty() && "store".has_prefix(kind) {
    Stored
  } else if !kind.is_empty() && "deflate".has_prefix(kind) {
    Deflate
  } else if !kind.is_empty() && "bzip2".has_prefix(kind) {
    Bzip2
  } else {
    if !quiet {
      message(
        name,
        "\tzip warning: valid compression methods are:  store, deflate, bzip2\n\tzip warning: unknown compression method found:  " +
        parsed.last_value("compression-method").unwrap_or("") +
        "\n",
      )
    }
    message(
      name, "\nzip error: Invalid command arguments (Option -Z (--compression-method):  unknown method)\n",
    )
    @env.exit(16)
  }
  let paths = if parsed.contains("names-stdin") { read_names() } else { [] }
  paths.append(named)
  let testing = parsed.contains("test")
  let limits = @zip.ReadLimits(
    max_entries=@archivefs.MAX_ENTRIES,
    max_entry_uncompressed_bytes=@archivefs.MAX_BYTES,
    max_total_uncompressed_bytes=@archivefs.MAX_BYTES,
  )
  if paths.is_empty() && testing && !parsed.contains("show-files") {
    let packed = @archivefs.read_archive(name)
    ignore(@zip.read_all(packed, limits~))
    if parsed.last_value("unzip-command") is Some(command) {
      verify_command(command, name, packed)
    }
    if !quiet {
      @stdio.stdout.text.write("test of " + name + " OK\n")
    }
    return
  }
  let includes = parsed.values("include")
  let excludes = parsed.values("exclude")
  let junk_paths = parsed.contains("junk-paths")
  let entries = @inputs.select(
    paths,
    recursive=parsed.contains("recursive"),
    junk_paths~,
    dates?,
    directories=!parsed.contains("no-dir-entries"),
    required=parsed.contains("must-match"),
    includes~,
    excludes~,
    warning => if !quiet { message(name, "\tzip warning: " + warning + "\n") },
  ) catch {
    @inputs.Missing(path) => {
      message(
        name,
        "zip I/O error: No such file or directory\nzip error: File not found or no read permission (" +
        path +
        ")\n",
      )
      @env.exit(18)
    }
    @inputs.Duplicate(first, second, entry) => {
      if !quiet {
        message(
          name,
          "\tzip warning:   first full name: " +
          first +
          "\n                      second full name: " +
          second +
          "\n                     name in zip file repeated: " +
          entry +
          "\n" +
          (if junk_paths {
            "                     this may be a result of using -j\n"
          } else {
            ""
          }),
        )
      }
      message(
        name, "\nzip error: Invalid command arguments (cannot repeat names in zip file)\n",
      )
      @env.exit(16)
    }
    error => raise error
  }
  if parsed.contains("show-files") {
    if paths.is_empty() && (!includes.is_empty() || !excludes.is_empty()) {
      raise ZipFailure(
        16, "\nzip error: Invalid command arguments (nothing to select from)\n",
      )
    }
    show_files(name, entries, only_archive=paths.is_empty(), quiet~)
    return
  }
  if entries.is_empty() {
    message(name, "\nzip error: Nothing to do! (" + name + ")\n")
    @env.exit(12)
  }
  let stored = compression is Stored ||
    parsed.last_occurrence(["0", "compression-method"]) == Some("0")
  let level = if stored {
    0
  } else {
    match
      parsed.last_occurrence(["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"]) {
      Some("0") => {
        if !quiet {
          message(name, "  adding: " + entries[0].name + "\n")
        }
        message(name, "\nzip error: Internal logic error (bad pack level)\n")
        @env.exit(5)
      }
      Some(number) => number[0].to_int() - '0'.to_int()
      None => 6
    }
  }
  if compression is Bzip2 && !stored {
    raise @archivefs.ArchiveError("BZip2 compression is unavailable")
  }
  let endings : @encoding.LineEndings = match
    parsed.last_occurrence(["to-crlf", "from-crlf"]) {
    Some("to-crlf") => ToCRLF
    Some("from-crlf") => FromCRLF
    _ => Preserve
  }
  let commenting = parsed.contains("entry-comments") ||
    parsed.contains("archive-comment")
  let (packed, written) = @encoding.create(
    entries,
    level~,
    suffixes=stored_suffixes(parsed.last_value("suffixes"), level),
    extra_times=!parsed.contains("no-extra"),
    zone?=dates.map(range => range.zone),
    endings~,
    descriptors=parsed.contains("force-descriptors"),
    comments?=if commenting {
      Some(written => {
        if !quiet {
          progress(name, written, parsed, endings, verbose~)
        }
        read_comments(name, written, parsed, quiet~)
      })
    } else {
      None
    },
  )
  if testing {
    ignore(@zip.read_all(packed, limits~))
    if parsed.last_value("unzip-command") is Some(command) && name != "-" {
      verify_command(command, name, packed)
    }
  }
  @archivefs.write_archive(name, packed)
  if !quiet {
    if !commenting {
      progress(name, written, parsed, endings, verbose~)
    }
    if verbose {
      totals(name, written)
    }
    if testing {
      message(name, "test of " + name + " OK\n")
    }
  }
}

///|
pub async fn run_main() -> Unit {
  let err = try zip(@env.args()[1:]) catch {
    ZipFailure(status, text) => {
      @stdio.stdout.text.write(text)
      @env.exit(status)
      return
    }
    TestFailure(archive) => {
      @stdio.stdout.text.write(
        "test of " +
        archive +
        " FAILED\n\nzip error: Zip file invalid, could not spawn unzip, or wrong unzip (original files unmodified)\n",
      )
      @env.exit(8)
      return
    }
    @archivefs.ArchiveError(msg) => msg
    @cli.CliError(option~, message~, ..) => message + ": " + option
    error => error.to_string()
  } noraise {
    _ => return
  }
  @stdio.stderr.text.write("zip: " + err + "\n")
  @env.exit(1)
}
