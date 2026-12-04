///|
async fn report(path : String, error : Error) -> Unit {
  if error is @usage.UnreadableDirectory {
    @stdio.stderr.text.write(
      "du: cannot read directory '\{path}': Permission denied\n",
    )
    return
  }
  if path != "" && error is (@os_error.OsError(_) as e) {
    @stdio.stderr.text.write(
      "du: cannot access '\{path}': " + os_message(e) + "\n",
    )
    return
  }
  let message = match error {
    @usage.DeviceIdUnavailable =>
      "--one-file-system requires filesystem device IDs for non-excluded children"
    Failure(reason) => reason
    @cli.CliError(option~, message~, ..) => message + ": " + option
    other => other.to_string()
  }
  @stdio.stderr.text.write(
    "du: " + (if path == "" { "" } else { path + ": " }) + message + "\n",
  )
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let parsed = @cli.parse(args, option_specs())
  let depths = parsed.values("max-depth").iter()
  let excludes = parsed.values("exclude").iter()
  let lists = parsed.values("exclude-from").iter()
  let patterns = @fswalk.Exclusions::new()
  let mut depth : Int64? = None
  let mut status = 0
  for option in parsed.order {
    match option {
      "help" => {
        @stdio.stdout.text.write(metadata_help())
        return 0
      }
      "version" => {
        @stdio.stdout.text.write("du \{MODULE_VERSION}\n")
        return 0
      }
      "exclude" => patterns.add(@utf8.encode(excludes.next().unwrap()))
      "exclude-from" => {
        let path = lists.next().unwrap()
        patterns.read_file(path) catch {
          @fswalk.ExcludeFileError(reason) => {
            @stdio.stderr.text.write(
              "du: " +
              @quoting.shell_name(path, colon=true) +
              ": " +
              reason +
              "\n",
            )
            status = 1
          }
        }
      }
      "max-depth" => {
        let value = depths.next().unwrap()
        try @usage.parse_depth(value) catch {
          _ => {
            @stdio.stderr.text.write(
              "du: invalid maximum depth " + @quoting.locale_word(value) + "\n",
            )
            status = 1
          }
        } noraise {
          limit => depth = Some(limit)
        }
      }
      _ => ()
    }
  }
  if status != 0 {
    @stdio.stderr.text.write("Try 'du --help' for more information.\n")
    return status
  }
  let summary = parsed.contains("summarize")
  guard !(parsed.contains("all") && summary) else {
    raise Failure(
      "cannot both summarize and show all entries\nTry 'du --help' for more information.",
    )
  }
  if summary && depth is Some(limit) {
    if limit == 0L {
      @stdio.stderr.text.write(
        "du: warning: summarizing is the same as using --max-depth=0\n",
      )
    } else {
      raise Failure(
        "warning: summarizing conflicts with --max-depth=\{limit}\nTry 'du --help' for more information.",
      )
    }
  }
  let threshold = parsed
    .values("threshold")
    .map(@usage.threshold)
    .last()
    .unwrap_or(0L)
  let block_size = parsed.values("block-size").map(@usage.output_unit).last()
  let time = match parsed.occurrences.get("time") {
    Some(values) => {
      let mut kind : @fsops.TimestampKind = ModificationTime
      for arg in values {
        kind = time_kind(arg)
      }
      Some(kind)
    }
    None => None
  }
  let apparent = parsed.contains("bytes") || parsed.contains("apparent-size")
  let inodes = parsed.contains("inodes")
  guard apparent || inodes else {
    raise Failure(
      "allocated block counts are unavailable; use --apparent-size or -b",
    )
  }
  if inodes && apparent {
    @stdio.stderr.text.write(
      "du: warning: options --apparent-size and -b are ineffective with --inodes\n",
    )
  }
  let unit : @usage.UnitSize = match
    parsed.last_occurrence([
      "bytes", "block-size", "kilobytes", "megabytes", "human-readable", "si",
    ]) {
    Some("human-readable") => Human(1024L)
    Some("si") => Human(1000L)
    Some("bytes") => Fixed(1L)
    Some("block-size") => block_size.unwrap()
    Some("megabytes") => Fixed(1048576L)
    Some("kilobytes") => Fixed(1024L)
    _ => default_unit()
  }
  let end = if parsed.contains("null") { "\u0000" } else { "\n" }
  let source = parsed.values("files0-from").last()
  let operands = match source {
    Some(list) => {
      if parsed.operands.get(0) is Some(extra) {
        raise Failure(
          "extra operand '\{extra}'\nfile operands cannot be combined with --files0-from\nTry 'du --help' for more information.",
        )
      }
      let names = []
      for i, entry in listed_names(list) {
        if entry.is_empty() {
          @stdio.stderr.text.write(
            "du: \{list}:\{i+1}: invalid zero-length file name\n",
          )
          status = 1
        } else if list == "-" && entry == b"-" {
          @stdio.stderr.text.write(
            "du: when reading file names from standard input, no file name of '-' allowed\n",
          )
          status = 1
        } else {
          try @utf8.decode(entry, ignore_bom=false) catch {
            _ => {
              @stdio.stderr.text.write(
                "du: \{list}:\{i+1}: filename cannot be represented by the MoonBit UTF-8 path API\n",
              )
              status = 1
            }
          } noraise {
            name => names.push(name)
          }
        }
      }
      names
    }
    None => if parsed.operands.is_empty() { ["."] } else { parsed.operands }
  }
  let format = match time {
    None => None
    Some(_) =>
      Some((@time_zone.load(), time_format(parsed.last_value("time-style"))))
  }
  let print_size : async (String, @usage.Total) -> Unit = (path, value) => {
    let timestamp = match format {
      None => ""
      Some((zone, pattern)) => {
        let t = value.latest.unwrap_or({ seconds: 0L, nanoseconds: 0, })
        let instant = zone.at_unix(t.seconds, nanosecond=t.nanoseconds)
        @time_zone.format(
          instant,
          pattern,
          abbreviation=zone.abbreviation(t.seconds),
        ) +
        "\t"
      }
    }
    @stdio.stdout.text.write(
      unit.format(value.size, inodes~) + "\t" + timestamp + path + end,
    )
  }
  let total = @usage.measure(
    operands[:],
    detail=if parsed.contains("all") {
      All
    } else if summary {
      Summary
    } else {
      Directories
    },
    max_depth=depth.unwrap_or(@int64.MAX_VALUE),
    links=match
      parsed.last_occurrence([
        "dereference", "dereference-args", "no-dereference",
      ]) {
      Some("dereference") => Logical
      Some("dereference-args") => Arguments
      _ => Physical
    },
    separate_dirs=parsed.contains("separate-dirs"),
    one_file_system=parsed.contains("one-file-system"),
    exclude=patterns,
    count_links=parsed.contains("count-links"),
    inodes~,
    time?,
    emit=(path, value) => {
      if threshold == @int64.MIN_VALUE ||
        (if threshold < 0L {
          value.size <= -threshold
        } else {
          value.size >= threshold
        }) {
        print_size(path, value)
      }
    },
    report=(path, error) => {
      status = 1
      report(path, error)
    },
  )
  if parsed.contains("total") {
    print_size("total", total)
  }
  status
}

///|
pub async fn run_main() -> Unit {
  let status = run(@env.args()[1:]) catch {
    error => {
      report("", error)
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
