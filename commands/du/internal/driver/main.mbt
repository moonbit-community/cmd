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
    other => other.to_string()
  }
  @stdio.stderr.text.write(
    "du: " + (if path == "" { "" } else { path + ": " }) + message + "\n",
  )
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let events = []
  let mut syntax_error = None
  let paths = @cli.scan_gnu_options(
    args,
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    exact_only=["--kilobytes"],
    (name, value) => {
      events.push((name, value))
      name == "help" || name == "version"
    },
  ) catch {
    @cli.CliError(message~, ..) => {
      syntax_error = Some(message)
      []
    }
  }
  let flags = Set([])
  let patterns = @fswalk.Exclusions::new()
  let mut depth : Int64? = None
  let mut status = 0
  let mut threshold = 0L
  let mut unit : @blocksize.UnitSize? = None
  let mut time : @fsops.TimestampKind? = None
  let mut style = None
  let mut source = None
  let mut links : @usage.Links = Physical
  for (option, value) in events {
    match option {
      "block-size" | "block-size-short" =>
        unit = Some(
          @blocksize.parse(
            value.unwrap(),
            option=if option == "block-size" { "--block-size" } else { "-B" },
          ),
        )
      "threshold" | "threshold-short" =>
        threshold = @blocksize.threshold(
          value.unwrap(),
          option=if option == "threshold" { "--threshold" } else { "-t" },
        )
      "kilobytes" => unit = Some(Fixed(1024UL))
      "megabytes" => unit = Some(Fixed(1048576UL))
      "bytes" => {
        flags.insert(option)
        unit = Some(Fixed(1UL))
      }
      "human-readable" => unit = Some(Human)
      "si" => unit = Some(Si)
      "time" => time = Some(time_kind(value))
      "time-style" => style = value
      "files0-from" => source = value
      "dereference" => links = Logical
      "dereference-args" => links = Arguments
      "no-dereference" => links = Physical
      "help" => {
        @stdio.stdout.text.write(metadata_help())
        return 0
      }
      "version" => {
        @stdio.stdout.text.write("du \{MODULE_VERSION}\n")
        return 0
      }
      "exclude" => patterns.add(@utf8.encode(value.unwrap()))
      "exclude-from" => {
        let path = value.unwrap()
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
        let value = value.unwrap()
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
      _ => flags.insert(option)
    }
  }
  if syntax_error is Some(message) {
    @stdio.stderr.text.write("du: " + message + "\n")
    status = 1
  }
  if status != 0 {
    @stdio.stderr.text.write("Try 'du --help' for more information.\n")
    return status
  }
  let summary = flags.contains("summarize")
  guard !(flags.contains("all") && summary) else {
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
  let apparent = flags.contains("bytes") || flags.contains("apparent-size")
  let inodes = flags.contains("inodes")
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
  let unit = unit.unwrap_or_else(default_unit)
  let end = if flags.contains("null") { "\u0000" } else { "\n" }
  let operands = match source {
    Some(list) => {
      if paths.get(0) is Some(extra) {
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
    None => if paths.is_empty() { ["."] } else { paths }
  }
  let format = match time {
    None => None
    Some(_) => Some((@time_zone.load(), time_format(style)))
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
      unit.format(value.size.reinterpret_as_uint64(), inodes~) +
      "\t" +
      timestamp +
      path +
      end,
    )
  }
  let total = @usage.measure(
    operands[:],
    detail=if flags.contains("all") {
      All
    } else if summary {
      Summary
    } else {
      Directories
    },
    max_depth=depth.unwrap_or(@int64.MAX_VALUE),
    links~,
    separate_dirs=flags.contains("separate-dirs"),
    one_file_system=flags.contains("one-file-system"),
    exclude=patterns,
    count_links=flags.contains("count-links"),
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
  if flags.contains("total") {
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
