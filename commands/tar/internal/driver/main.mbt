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
  let appending = operation is ("append" | "update")
  let editing = appending || operation is ("delete" | "concatenate")
  let mode = if appending { "create" } else { operation }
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
    (path == "-" || !(mode == "create" || editing)) {
    raise TarUsage("Verification requires a local archive output")
  }
  let interval = checkpoint(parsed)
  let backup = backup_suffix(parsed)
  if editing && !(@fs.kind(path, follow_symlink=false) is Regular) {
    raise TarUsage("Editing requires a regular archive file")
  }
  if mode == "concatenate" {
    guard !parsed.operands.is_empty() &&
      !parsed.contains("directory") &&
      !parsed.contains("files-from") else {
      raise TarUsage("Concatenation needs archive file operands")
    }
    let body = @buffer.Buffer()
    for file in [path, ..parsed.operands] {
      guard file != "-" else {
        raise TarUsage("Concatenation requires local archive files")
      }
      let input = archive_body(@archivefs.read_archive(file))
      guard body.length() + input.length() <= @archivefs.MAX_BYTES else {
        raise TarUsage("Archive size limit exceeded")
      }
      body.write_bytesview(input)
    }
    let result = finish_archive(body, record_size)
    write_image(path, result, parsed, editing=true)
    report_records(parsed, interval, result.length(), record_size, writing=true)
    return
  }
  let label = parsed.last_value("label")
  let show_transformed = parsed.contains("show-transformed-names")
  let top = top_directory(parsed, path)
  let test_label = mode == "test-label"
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
  if mode == "delete" && !has_operands {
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
  if mode == "create" || test_label {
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
    if mode == "create" && !has_operands {
      raise TarUsage("Cowardly refusing to create an empty archive")
    }
  }
  let index_path = parsed.last_value("index-file")
  let index_id = match index_path {
    Some(output) => {
      let id = @fsops.output_identity(output)
      let conflict = if path == "-" {
        mode != "create" && id is Some(_) && @terminal.stdin_identity() == id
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
      None if (mode == "create" && path == "-") || parsed.contains("to-stdout") =>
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
      (if mode == "extract" && !volume.pax { 1 } else { 0 })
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
  let disk = mode == "extract" && !parsed.contains("to-stdout")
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
    create=mode == "create",
    quoting~,
    warnings=settings.warnings,
    archive_stdin=mode != "create" && path == "-",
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
      if mode == "create" {
        members.fatal = Some(message)
      } else {
        members.actions.push((members.names.length(), Stop(message)))
      }
    error => raise error
  }
  if mode == "delete" && members.names.is_empty() {
    raise TarUsage("Missing members to delete")
  }
  if index_id is Some(id) && members.seen.any(item => item.0 == Physical(id)) {
    raise @archivefs.ArchiveError("index file is also a file list")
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
    let warn_missing = parsed.contains("ignore-failed-read")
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
    let filtering = operation == "update" || !new_times.is_empty()
    let old = if appending {
      let bytes = archive_read.data()
      archive_body(bytes)
    } else {
      b""[:]
    }
    let previous : Map[String, Int64] = Map([])
    if operation == "update" {
      for entry in @ustar.read(archive_read.data()) {
        let (time, _) = entry.modified()
        previous[entry.name] = time
      }
    }
    let source_times : Array[Int64] = []
    let mut missed = false
    let mut notice = 0
    fn append_notices(operand : Int32, position : Int32) {
      while members.actions.get(notice) is Some((before, action)) &&
            before <= operand {
        if action is Report(message) {
          errors.push((position, message))
        }
        notice += 1
      }
    }
    let ignores : Array[DirectoryIgnore] = []
    let devices : Map[Int32, UInt64] = Map([])
    let mounts = @mountinfo.Table::new()
    let stay_on_device = parsed.contains("one-file-system")
    let collected = @archivefs.collect(
      paths,
      dereference=parsed.contains("dereference"),
      include_file?=if filtering {
        Some((source, name) => {
          let modified = @fsops.read_file_timestamp(source, ModificationTime)
          if previous.get(name) is Some(old_time) &&
            modified.seconds <= old_time {
            return false
          }
          if new_times.is_empty() {
            return true
          }
          let threshold : @fsops.FileTimestamp = {
            seconds: cutoff,
            nanoseconds: nanos,
          }
          @fsops.compare_timestamps(modified, threshold) > 0 ||
          (
            parsed.contains("newer") &&
            @fsops.compare_timestamps(
              @fsops.read_file_timestamp(source, StatusChangeTime),
              threshold,
            ) >
            0
          )
        })
      } else {
        None
      },
      on_mtime?=if appending ||
        clamp ||
        (zone is Some(_) && parsed.contains("mtime")) {
        Some(t => source_times.push(t))
      } else {
        None
      },
      check_source?=index_id.map(id => {
        source => {
          guard @xfs.identity(source) is Some(input) else {
            raise @archivefs.ArchiveError(
              "cannot identify input file: " + source,
            )
          }
          if input == id {
            raise @archivefs.ArchiveError(
              "index file is also an input file: " + source,
            )
          }
        }
      }),
      recursive=members.options.recursive,
      preserve_names=true,
      hard_dereference=filtering || parsed.contains("hard-dereference"),
      on_operand=append_notices,
      inspect_directory?=if members.tags.is_empty() &&
        members.ignores.is_empty() &&
        !stay_on_device {
        None
      } else {
        Some((i, source, name, position) => {
          if stay_on_device {
            let device = mounts
              .lookup(@mountinfo.file_numbers(source, Directory).mount_id)
              .device()
            if devices.get_or_init(i, () => device) != device {
              return DirectoryOnly
            }
          }
          let children = members.tagged_directory(
            i,
            source,
            name,
            position,
            verbose=verbosity > 0 && settings.warnings.cachedir,
            errors,
          )
          if children is AllChildren &&
            !members.ignores.is_empty() &&
            members.names[i].options.recursive {
            members.read_ignores(ignores, i, source)
          }
          children
        })
      },
      directory_for_operand=i => {
        members.directories.0[members.names[i].directory].resolved.unwrap()
      },
      order_children=children => settings.order.apply(children),
      missing=(position, name, kind) => {
        missed = !warn_missing
        if name.is_empty() {
          errors.push(
            (position, b"tar: Substituting `.' for empty member name\n"),
          )
        }
        if warn_missing && !settings.warnings.failed_read {
          return
        }
        let reason = if kind == NotDirectory {
          "Not a directory"
        } else {
          "No such file or directory"
        }
        errors.push(
          (
            position,
            b"tar: " +
            quoting.name(@utf8.encode(name), colon=true) +
            @utf8.encode(
              (if warn_missing { ": Warning: " } else { ": " }) +
              "Cannot stat: " +
              reason +
              "\n",
            ),
          ),
        )
      },
      for_operand=i => {
        let operand = members.names[i]
        ignores.clear()
        let active = members.rules[:operand.exclusions]
        let exclude = if active.is_empty() && members.ignores.is_empty() {
          None
        } else {
          Some(path => @ustar.excluded(active, path) || ignored(ignores, path))
        }
        { recursive: operand.options.recursive, exclude, }
      },
    )
    append_notices(paths.length(), collected.length())
    let use_source = appending && !parsed.contains("mtime")
    let mtime = if use_source { 0o77777777777L } else { mtime }
    let stored = settings.transforms.stored(collected)
    let image = @ustar.write(
      stored,
      record_size~,
      options={ ..settings.headers, mtime, mtime_nanos, },
      label?=label.map(name => (name, @env.now().reinterpret_as_int64() / 1000L)),
      clamp?=if clamp || use_source { Some(source_times[:]) } else { None },
    )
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
    if appending {
      guard !missed &&
        !members.failed &&
        members.fatal is None &&
        members.trailing.is_empty() else {
        raise TarUsage("Cannot update archive after input errors")
      }
      let body = @buffer.Buffer()
      body.write_bytesview(old)
      body.write_bytesview(archive_body(archive))
      let joined = finish_archive(body, record_size)
      write_image(path, joined, parsed, editing=true)
      report_records(
        parsed,
        interval,
        joined.length(),
        record_size,
        writing=true,
      )
    } else {
      write_image(path, archive, parsed, editing=false)
      report_records(
        parsed,
        interval,
        archive.length(),
        record_size,
        writing=true,
      )
    }
    if label is Some(name) && !(settings.headers.format is Pax) {
      show_volume(listing, { name, block: 0, mtime: 0L, pax: false, })
    }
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
    if missed || members.failed || !members.trailing.is_empty() {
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
  let (selection, records) = archive_read.scan(
    members,
    validate_tail=disk || editing,
    label_only=test_label,
    block_numbers~,
    omitted_dirs=parsed.contains("show-omitted-dirs"),
  )
  report_records(
    parsed,
    interval,
    archive_read.data().length(),
    record_size,
    writing=false,
  )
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
    if mode == "extract" && output_name.is_empty() {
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
        let block = entry.header_block + (if mode == "extract" { 1 } else { 0 })
        "block \{block}: "
      } else {
        ""
      }
      listing.write(@utf8.encode(prefix) + line + b"\n")
    }
    if mode == "compare" && !output_name.is_empty() {
      if @archivefs.ExtractionPlan::new().add({
          name: output_name,
          content: entry.content,
        })
        is Some(target) &&
        !target.matches(root) {
        listing.write(@utf8.encode(output_name + ": Contents differ\n"))
        different = true
      }
    }
    if mode == "extract" {
      if parsed.contains("to-stdout") {
        match entry.content {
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
        let bits = if permissions && entry.content is Regular(_) {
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
  if mode == "delete" {
    let data = archive_body(archive_read.data())
    let body = @buffer.Buffer()
    let mut pos = 0
    for record in records {
      if record is Selected(entry, _) {
        body.write_bytesview(data[pos:entry.first_block * 512])
        pos = entry.end_block * 512
      }
    }
    body.write_bytesview(data[pos:])
    write_image(path, finish_archive(body, record_size), parsed, editing=true)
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
