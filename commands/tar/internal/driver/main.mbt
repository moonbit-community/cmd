///|
fn parse_args(
  args : ArrayView[String],
) -> (@args.ParsedArgs, Array[MemberArgument]) raise {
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
  let members : Array[MemberArgument] = []
  let order = []
  let occurrences : Map[String, Array[String?]] = Map([])
  let operands = @args.scan_gnu_options(
    tokens,
    specs,
    posix=false,
    on_operand=value => members.push(Name(@utf8.encode(value))),
    (name, value) => {
      order.push(name)
      occurrences.get_or_init(name, () => []).push(value)
      if member_option(name) {
        members.push(Option(name, value.map(v => @utf8.encode(v))))
      }
      name
      is ("help"
      | "version"
      | "usage"
      | "show-defaults"
      | "show-snapshot-field-ranges")
    },
  ) catch {
    CliError(message~, ..) => {
      // A fatal value in the consumed prefix precedes a later syntax error.
      ignore(archive_options({ order, occurrences, operands: [], }))
      raise TarSyntax(message)
    }
  }
  ({ order, occurrences, operands, }, members)
}

///|
async fn tar(args : ArrayView[String]) -> Unit {
  let (parsed, arguments) = parse_args(args)
  let settings = archive_options(parsed)
  for option in parsed.order {
    match option {
      "show-defaults" => {
        @stdio.stdout.text.write(
          "--format=gnu -f- -b20 --quoting-style=escape --rmt-command=/usr/sbin/rmt --rsh-command=/usr/bin/rsh\n",
        )
        return
      }
      "show-snapshot-field-ranges" => {
        @stdio.stdout.text.write(
          "This tar's snapshot file field ranges are\n   (field name      => [ min, max ]):\n\n    nfs             => [ 0, 1 ],\n    timestamp_sec   => [ -9223372036854775808, 9223372036854775807 ],\n    timestamp_nsec  => [ 0, 999999999 ],\n    dev             => [ 0, 18446744073709551615 ],\n    ino             => [ 0, 18446744073709551615 ],\n\n",
        )
        return
      }
      "same-owner"
      | "codec"
      | "program"
      | "interactive"
      | "absolute-names"
      | "multi-volume"
      | "volume-control"
      | "incremental"
      | "snapshot"
      | "sparse"
      | "sparse-settings"
      | "metadata"
      | "metadata-pattern"
      | "mapping"
      | "check-links"
      | "atime-preserve"
      | "destructive"
      | "directory-restore" =>
        raise TarUsage("Unsupported archive option: " + option)
      "help" => {
        @stdio.stdout.text.write(metadata_help())
        return
      }
      "usage" => {
        @stdio.stdout.text.write(
          metadata_help().split("\n").next().unwrap().to_owned() + "\n",
        )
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
  guard settings.operation is Some(operation) else {
    raise TarUsage(
      "You must specify one of the '-Acdtrux', '--delete' or '--test-label' options",
    )
  }
  guard parsed.values("file").length() <= 1 else {
    raise TarUsage("Multiple archive files require '-M' option")
  }
  let path = parsed.last_value("file").unwrap_or("-")
  let appending = operation is (Append | Update)
  let editing = appending || operation is (Delete | Concatenate)
  let writing = appending || operation == Create
  if editing &&
    (
      path == "-" ||
      parsed.contains("gzip") ||
      parsed.contains("ignore-zeros") ||
      parsed.contains("auto-compress")
    ) {
    raise TarUsage("Editing requires a local uncompressed archive")
  }
  if parsed.contains("verify") &&
    (path == "-" || !(operation == Create || editing)) {
    raise TarUsage("Verification requires a local archive output")
  }
  let interval = checkpoint(parsed)
  let backup = backup_suffix(parsed)
  if editing && !(@fs.kind(path, follow_symlink=false) is Regular) {
    raise TarUsage("Editing requires a regular archive file")
  }
  if operation == Concatenate {
    let result = concatenate(path, parsed, record_size)
    operation.write_image(path, result, parsed, backup)
    report_records(
      parsed,
      interval,
      result.length().to_int64(),
      record_size,
      writing=true,
    )
    return
  }
  let label = parsed.last_value("label")
  let show_transformed = parsed.contains("show-transformed-names")
  let top = top_directory(parsed, path)
  let test_label = operation == TestLabel
  let clamp = parsed.contains("clamp-mtime")
  if clamp && !parsed.contains("mtime") {
    raise TarUsage("--clamp-mtime needs a date specified using --mtime")
  }
  let utc = parsed.contains("utc")
  let has_operands = !parsed.operands.is_empty() ||
    parsed.contains("add-file") ||
    parsed.contains("files-from")
  let verbosity = if utc {
    2
  } else {
    parsed.occurrences.get("verbose").unwrap_or([]).length() +
    parsed.occurrences.get("list").unwrap_or([]).length() +
    (if test_label && !has_operands { 1 } else { 0 })
  }
  if operation == Delete && !has_operands {
    raise TarUsage("Refusing to delete all members without a file list")
  }
  let block_numbers = parsed.contains("block-number")
  let zone = if verbosity >= 2 { Some(@time_zone.load(utc~)) } else { None }
  let numeric_owner = parsed.contains("numeric-owner")
  let full_time = parsed.contains("full-time")
  let (mtime, mtime_nanos) = header_time(
    parsed.values("mtime"),
    verbose=verbosity > 0,
    utc~,
  )
  let start = parsed.last_value("starting-file")
  let same_order = parsed.contains("same-order")
  if occurrence != 0UL && !has_operands {
    raise TarUsage("--occurrence is meaningless without a file list")
  }
  if writing || test_label {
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
      let operation = if test_label { "--test-label" } else { "-c" }
      raise TarUsage("'\{option}' cannot be used with '\{operation}'")
    }
    if writing && !has_operands {
      raise TarUsage("Cowardly refusing to create an empty archive")
    }
  }
  let index_path = parsed.last_value("index-file")
  let index_id = match index_path {
    Some(output) => {
      let id = @fsops.output_identity(output)
      let conflict = if path == "-" {
        !writing && id is Some(_) && @terminal.stdin_identity() == id
      } else {
        path == output || (id is Some(_) && @fsops.output_identity(path) == id)
      }
      if conflict {
        raise @archivefs.ArchiveError("index file is also the archive")
      }
      id
    }
    None => None
  }
  async fn open_index() -> @fs.File? {
    guard index_path is Some(path) else { return None }
    Some(
      @fs.open(
        path,
        mode=WriteOnly,
        create_mode=if index_id is None { CreateNew } else { TruncateExisting },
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
  }
  fn listing_writer(index : @fs.File?) -> &@io.BinaryWriter {
    match index {
      Some(file) => (file : &@io.BinaryWriter)
      None if (writing && path == "-") || parsed.contains("to-stdout") =>
        (@stdio.stderr : &@io.BinaryWriter)
      None => (@stdio.stdout : &@io.BinaryWriter)
    }
  }
  async fn show_volume(
    listing : &@io.BinaryWriter,
    volume : @ustar.Volume,
  ) -> Unit {
    guard verbosity > 0 else { return }
    let block = volume.block +
      (if operation == Extract && !volume.pax { 1 } else { 0 })
    let prefix = if block_numbers { "block \{block}: " } else { "" }
    let name = quoting.name(@utf8.encode(volume.name))
    if zone is Some(zone) {
      let time = @time_zone.format(
        zone.at_unix(volume.mtime),
        if full_time {
          "%Y-%m-%d %H:%M:%S"
        } else {
          "%Y-%m-%d %H:%M"
        },
      )
      listing.write(
        @utf8.encode(prefix + "V--------- 0/0               0 " + time + " ") +
        name +
        b"--Volume Header--\n",
      )
    } else {
      listing.write(@utf8.encode(prefix) + name + b"\n")
    }
  }
  let disk = operation == Extract && !parsed.contains("to-stdout")
  let archive_read : ArchiveRead = {
    path,
    gzip: parsed.contains("gzip"),
    ignore_zeros: parsed.contains("ignore-zeros"),
    pax: settings.headers.pax,
    label,
    same_order,
    occurrence,
    start,
    names: { transforms: settings.transforms, top, strip, },
    // Editing must never auto-decompress an existing file and silently
    // replace it with an uncompressed archive.
    bytes: if editing {
      Some(@archivefs.read_archive(path))
    } else {
      None
    },
  }
  let ordered_inputs = disk &&
    same_order &&
    (parsed.contains("files-from") || parsed.contains("exclude-from"))
  let members = MemberOptions::new(
    create=writing,
    quoting~,
    warnings=settings.warnings,
    archive_stdin=!writing && path == "-",
    may_change_directory=ordered_inputs ||
      parsed.contains("directory") ||
      parsed.contains("files-from"),
    planned_lists?=if ordered_inputs {
      Some({ archive: archive_read, entries: Map([]), operand_count: 0, })
    } else {
      None
    },
  )
  members.consume(arguments, None) catch {
    TarBytes(message) =>
      if writing {
        members.fatal = Some(message)
      } else {
        members.actions.push((members.names.length(), Stop(message)))
      }
    error => raise error
  }
  if operation == Delete && members.names.is_empty() {
    raise TarUsage("Missing members to delete")
  }
  if index_id is Some(id) && members.seen.any(item => item.0 == Physical(id)) {
    raise @archivefs.ArchiveError("index file is also a file list")
  }
  if writing {
    let gzip = (
        parsed.last_occurrence(["auto-compress", "no-auto-compress"]) ==
        Some("auto-compress") &&
        auto_gzip(path)
      ) ||
      parsed.contains("gzip")
    let new_times = parsed.values("newer") + parsed.values("newer-mtime")
    guard new_times.length() <= 1 else {
      raise TarUsage("More than one threshold date")
    }
    let (cutoff, nanos) = header_time(new_times, verbose=false, utc~)
    let previous : Map[String, Int64] = Map([])
    let old = if appending {
      let entries = []
      let body = archive_body(
        archive_read.bytes.unwrap(),
        entries?=if operation == Update { Some(entries) } else { None },
      )
      for entry in entries {
        let (time, _) = entry.modified()
        previous[entry.name] = time
      }
      body
    } else {
      b""[:]
    }
    let (collected, source_times, errors) = members.collect(
      parsed,
      settings,
      index_id,
      previous,
      threshold=if new_times.is_empty() {
        None
      } else {
        Some({ seconds: cutoff, nanoseconds: nanos, })
      },
      track_times=appending ||
        clamp ||
        (zone is Some(_) && parsed.contains("mtime")),
      verbose=verbosity > 0,
    )
    if appending &&
      (
        members.failed ||
        members.fatal is Some(_) ||
        !members.trailing.is_empty()
      ) {
      raise TarUsage("Cannot update archive after input errors")
    }
    let use_source = appending && !parsed.contains("mtime")
    let mtime = if use_source { 0o77777777777L } else { mtime }
    let stored = settings.transforms.stored(collected)
    let image = @ustar.write(
      stored,
      record_size~,
      options={ ..settings.headers, mtime, mtime_nanos, },
      label?=label.map(name => (name, @env.now().reinterpret_as_int64() / 1000L)),
      prefix=old,
      clamp?=if clamp || use_source { Some(source_times[:]) } else { None },
    )
    if appending {
      ignore(@ustar.scan(Image(image.bytes), _ => ()))
    }
    let output = if members.fatal is Some(_) {
      image.bytes[:image.flushed_length]
    } else {
      image.bytes[:]
    }
    let archive = if gzip { @gzip.compress(output)[:] } else { output }
    guard archive.length() <= @archivefs.MAX_BYTES else {
      raise @archivefs.ArchiveError("archive size limit exceeded")
    }
    let index = open_index()
    defer (if index is Some(file) { file.close() })
    let listing = listing_writer(index)
    operation.write_image(path, archive, parsed, backup)
    report_records(
      parsed,
      interval,
      archive.length().to_int64(),
      record_size,
      writing=true,
    )
    if label is Some(name) && !(settings.headers.format is Pax) {
      show_volume(listing, { name, block: 0, mtime: 0L, pax: false, })
    }
    if verbosity > 0 || !errors.is_empty() {
      let headers = if verbosity > 0 && (zone is Some(_) || block_numbers) {
        @ustar.read(image.bytes[old.length():])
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
        let display = quoting.name(
          @utf8.encode(
            if show_transformed {
              stored[i].name
            } else {
              item.name
            },
          ),
        )
        let line = if zone is Some(zone) {
          headers[i].describe(
            zone,
            source_mtime?=source_times.get(i),
            numeric_owner~,
            full_time~,
            display_name=display,
            quote_target=raw => quoting.name(raw),
          )
        } else {
          display
        }
        let prefix = if block_numbers {
          "block \{headers[i].first_block}: "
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
    if members.failed || !members.trailing.is_empty() {
      raise @archivefs.ArchiveError(
        "Exiting with failure status due to previous errors",
      )
    }
    return
  }
  let index = open_index()
  defer (if index is Some(file) { file.close() })
  let listing = listing_writer(index)
  let mut action_index = 0
  async fn read_options_through(operand : Int32, pending : Bool) -> Unit {
    while members.actions.get(action_index) is Some((before, action)) &&
          before <= operand {
      action_index += 1
      match action {
        Report(message) => @stdio.stderr.write(message)
        Stop(message) => raise TarBytes(message)
        OpenDirectory(index) =>
          if pending {
            ignore(members.directories.open(index, quoting, pending~))
          }
      }
    }
  }
  read_options_through(
    if same_order {
      0
    } else {
      members.names.length()
    },
    false,
  )
  let (selection, records, size) = archive_read.scan(
    members,
    list=operation == List,
    count_bytes=parsed.contains("totals") || interval > 0,
    validate_tail=disk || editing,
    label_only=test_label,
    block_numbers~,
    omitted_dirs=parsed.contains("show-omitted-dirs"),
  )
  report_records(parsed, interval, size, record_size, writing=false)
  if test_label {
    let volume = match records.get(0) {
      Some(Volume(v)) => {
        show_volume(listing, v)
        Some(v)
      }
      _ => None
    }
    if !members.names.is_empty() &&
      !(volume is Some(v) && selection.matches_label(v.name)) {
      if verbosity > 0 {
        @stdio.stderr.text.write("tar: Archive label mismatch\n")
      }
      if members.names.any(item => {
          item.options.wildcards is Default && looks_like_pattern(item.name)
        }) {
        warn_pattern()
      }
      raise StatusOne
    }
    return
  }
  let skip_existing = parsed.contains("skip-old-files")
  let keep_newer = parsed.contains("keep-newer-files")
  let replacing = parsed.contains("overwrite") ||
    parsed.contains("unlink-first") ||
    keep_newer ||
    backup is Some(_)
  guard !(replacing && (parsed.contains("keep-old-files") || skip_existing)) else {
    raise TarUsage("Conflicting file replacement options")
  }
  let permissions = parsed.last_occurrence([
      "same-permissions", "no-same-permissions",
    ]) ==
    Some("same-permissions")
  let mut different = false
  let targets = []
  if disk {
    members.plan_targets(records, skip_existing~, (_, _, target) => {
      targets.push(target)
    })
  }
  let output = targets.iter()
  let removed : Set[(String, Bool)] = Set([])
  let mut root = "."
  let mut pax_volume = None
  for record in records {
    let (entry, output_name) = match record {
      Volume(volume) => {
        if volume.pax {
          pax_volume = Some(volume)
        } else {
          show_volume(listing, volume)
        }
        continue
      }
      EmptyName(hard_link~) => {
        let what = if hard_link { "hard link target" } else { "member name" }
        @stdio.stderr.text.write("tar: Substituting `.' for empty \{what}\n")
        continue
      }
      RemovedPrefix(prefix, hard_link~) => {
        if !removed.contains((prefix, hard_link)) {
          removed.insert((prefix, hard_link))
          let what = if hard_link {
            "hard link targets"
          } else {
            "member names"
          }
          @stdio.stderr.text.write(
            "tar: Removing leading `\{prefix}' from \{what}\n",
          )
        }
        continue
      }
      Selected(entry, name) => {
        if pax_volume is Some(volume) && entry.first_block != entry.header_block {
          show_volume(listing, volume)
          pax_volume = None
        }
        (entry, name)
      }
      ReadNames(position) => {
        read_options_through(position, false)
        continue
      }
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
    if operation == Extract && output_name.is_empty() {
      continue
    }
    if verbosity > 0 {
      let display = if show_transformed && entry.name.has_suffix("/") {
        quoting.name(@utf8.encode(output_name)) + b"/"
      } else {
        quoting.name(
          @utf8.encode(if show_transformed { output_name } else { entry.name }),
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
        let block = entry.header_block +
          (if operation == Extract { 1 } else { 0 })
        "block \{block}: "
      } else {
        ""
      }
      listing.write(@utf8.encode(prefix) + line + b"\n")
    }
    if operation == Compare && !output_name.is_empty() {
      if @archivefs.ExtractionPlan::new().add({
          name: output_name,
          content: entry.content(),
        })
        is Some(target) &&
        !target.matches(root) {
        listing.write(@utf8.encode(output_name + ": Contents differ\n"))
        different = true
      }
    }
    if operation == Extract {
      if parsed.contains("to-stdout") {
        match entry.content() {
          Regular(payload) => @stdio.stdout.write(payload)
          Directory | HardLink(_) | Special => ()
        }
      } else {
        let target = output.next().unwrap()
        let mut created = false
        let replacement : @archivefs.Replacement? = if replacing {
          Some({
            archive: path,
            backup,
            newer_than: if keep_newer {
              Some(entry.modified().0)
            } else {
              None
            },
            freshen: false,
          })
        } else {
          None
        }
        let bits = if permissions && entry.content() is Regular(_) {
          Some(entry.permissions())
        } else {
          None
        }
        target.write(root, replacement?, on_create=file => {
          if bits is Some(mode) {
            @fs.chmod(file, mode)
          }
          created = true
        })
        if !created && skip_existing && settings.warnings.existing_file {
          let name = quoting.name(
            @utf8.encode(output_name.trim_end(chars="/")),
            colon=true,
          )
          @stdio.stderr.write(b"tar: " + name + b": skipping existing file\n")
        }
      }
    }
  }
  let missing = selection.missing()
  let mut missing_names = false
  for item in missing {
    let (name, warn, reason) = match item {
      ReadNames(position) => {
        read_options_through(position, true)
        continue
      }
      NotFound(name, warn~) => (name, warn, ": Not found in archive\n")
      MissingOccurrence(name, warn~) =>
        (name, warn, ": Required occurrence not found in archive\n")
    }
    missing_names = true
    if warn && looks_like_pattern(name) {
      warn_pattern()
    }
    @stdio.stderr.write(
      b"tar: " + quoting.name(name, colon=true) + @utf8.encode(reason),
    )
  }
  read_options_through(members.names.length(), true)
  if missing_names || members.failed {
    raise @archivefs.ArchiveError(
      "Exiting with failure status due to previous errors",
    )
  }
  if different {
    raise StatusOne
  }
  if operation == Delete {
    let result = delete_members(
      archive_read.bytes.unwrap(),
      records,
      record_size,
    )
    operation.write_image(path, result, parsed, backup)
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
    StatusOne => {
      @env.exit(1)
      return
    }
    TarUsage(msg) | @ustar.InvalidLabel(msg) | @ustar.TransformError(msg) =>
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
    @args.CliError::CliError(option~, message~, ..) => message + ": " + option
    error => error.to_string()
  } noraise {
    _ => return
  }
  @stdio.stderr.text.write("tar: " + err + "\n")
  @env.exit(2)
}
