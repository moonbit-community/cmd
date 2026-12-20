///|
priv struct Entry {
  path : String
  root : String
  depth : Int32
  lookup : String
  follows_links : Bool
  mut kind : @fs.FileKind?
  ignore_race : Bool
  mut stat : EntryStat
  mut identity : FindMetadata[@xfs.FileIdentity]
  filesystems : @mountinfo.Table
  mut numbers : FindMetadata[@mountinfo.Numbers]
  mut size : FindMetadata[Int64]
  mut atime : FindMetadata[@fsops.FileTimestamp]
  mut mtime : FindMetadata[@fsops.FileTimestamp]
  mut ctime : FindMetadata[@fsops.FileTimestamp]
  mut failed : Bool
  directory : DirectoryVisit?
}

///|
priv enum EntryStat {
  Loaded
  Pending(MetadataNeeds, error_reported~ : Bool)
}

///|
fn base_name(path : String, keep_separator~ : Bool = false) -> String {
  let mut end = path.length()
  while end > 1 && path_separator(path[end - 1]) {
    end -= 1
  }
  if end == 1 && path_separator(path[0]) {
    return "/"
  }
  let mut start = end
  while start > 0 && !path_separator(path[start - 1]) {
    start -= 1
  }
  if keep_separator && end < path.length() {
    return path[start:end].to_owned() + "/"
  }
  path[start:end].to_owned()
}

///|
fn kind_code(kind : @fs.FileKind) -> Byte {
  match kind {
    Regular => b'f'
    Directory => b'd'
    SymLink => b'l'
    Pipe => b'p'
    Socket => b's'
    BlockDevice => b'b'
    CharDevice => b'c'
    _ => b'U'
  }
}

///|
fn path_separator(unit : UInt16) -> Bool {
  unit == '/' || (@async.platform is Windows && unit == '\\')
}

///|
fn join_path(parent : String, name : String) -> String {
  if parent.is_empty() {
    return name
  }
  if path_separator(parent[parent.length() - 1]) ||
    (
      @async.platform is Windows &&
      parent.length() == 2 &&
      parent[1] == ':' &&
      (parent[0] is ('A'..<='Z') || parent[0] is ('a'..<='z'))
    ) {
    return parent + name
  }
  parent + "/" + name
}

///|
fn find_parser(
  tokens : Array[String],
  outputs : FindOutputs,
  pins : Array[@xfs.File],
  links~ : @expression.LinkMode = Physical,
  roots~ : Array[String] = [],
  optimization~ : @expression.Optimization = Basic,
  trace_stat~ : Bool = false,
  now~ : @fsops.FileTimestamp = @fsops.current_timestamp(),
) -> Parser {
  {
    tokens,
    roots,
    links,
    optimization,
    dialect: Emacs,
    warnings: if @env.get_env_var("POSIXLY_CORRECT") is Some(_) {
      Posix
    } else if @platform.terminal_output_enabled(IfTerminal, Stdin) {
      Warn
    } else {
      Quiet
    },
    warn: message => @stdio.stderr.write(b"find: warning: " + message + b"\n"),
    ignore_race: false,
    pos: 0,
    now,
    daystart: None,
    min_depth: 0,
    max_depth: 0x7FFFFFFF,
    depth_first: false,
    same_device: false,
    filesystems: @mountinfo.Table::new(),
    explicit_depth: false,
    actions: [],
    files_from: None,
    path_exists: path => {
      @fs.exists(path) catch {
        @os_error.OsError(_, ..) => false
        error => raise error
      }
    },
    open_output: path => outputs.open(path),
    read_identity: (path, follow) => {
      reference_identity(path, follow, pins, trace_stat~) catch {
        err =>
          raise @expression.ParseError(
            @quoting.locale_word(path) +
            ": " +
            metadata_message(err, "file identity"),
          )
      }
    },
    read_reference: (kind, path, follow) => {
      try {
        if trace_stat {
          trace_stat_call(path)
        }
        let lookup = find_lookup_path(path)
        stat_reference(
          follow,
          dereference => {
            @fsops.read_file_timestamp(lookup, kind, follow_symlink=dereference)
          },
          trace=if trace_stat { Some(path) } else { None },
        )
      } catch {
        err =>
          raise @expression.ParseError(
            @quoting.locale_word(path) + ": " + find_error_message(err),
          )
      }
    },
  }
}

///|
async fn run_find(argv : ArrayView[String], outputs : FindOutputs) -> Bool {
  let debug = FindDebug::new()
  let mut offset = 0
  let mut links : @expression.LinkMode = Physical
  let mut optimization : @expression.Optimization = Basic
  let mut level : StringView = "1"
  while argv.get(offset) is Some(arg) {
    match arg {
      "-P" => links = Physical
      "-H" => links = Arguments
      "-L" => links = Logical
      "-D" => {
        offset += 1
        guard argv.get(offset) is Some(flags) else {
          raise @expression.ParseError(
            "Missing argument after the -D option.\nTry 'find --help' for more information.",
          )
        }
        if debug.parse(flags) {
          return false
        }
      }
      _ if arg.has_prefix("-O") => {
        optimization = @expression.Optimization::parse(arg[2:])
        level = arg[2:]
      }
      _ => break
    }
    offset += 1
  }
  if argv.get(offset) == Some("--") {
    offset += 1
  }
  let args = argv[offset:]
  let now = @fsops.current_timestamp()
  if debug.time {
    let zone = load_find_zone()
    let start = @time_zone.format(
      zone.at_unix(now.seconds - 86400L),
      "%a %b %e %T %Y",
    )
    @stdio.stderr.text.write("cur_day_start = \{start}\n")
  }
  if args is ["--version" | "-version"] {
    @stdio.stdout.text.write("find \{MODULE_VERSION}\n")
    return false
  }
  if args is ["--help" | "-help"] {
    @stdio.stdout.text.write(metadata_help())
    return false
  }
  let paths : Array[String] = []
  let mut pos = 0
  while pos < args.length() &&
        !@expression.looks_like_expression(args[pos], leading=true) {
    paths.push(args[pos])
    pos += 1
  }
  let pins : Array[@xfs.File] = []
  defer pins.each(file => file.close())
  let parser = find_parser(
    args[pos:].to_owned(),
    outputs,
    pins,
    links~,
    roots=paths,
    optimization~,
    trace_stat=debug.stat,
    now~,
  )
  if debug.expression is Some(trace) {
    trace.set_level(level)
  }
  let expression = parser.parse(trace=debug.expression)
  if parser.actions.any(a => a is Delete) &&
    !parser.explicit_depth &&
    expression.contains_prune() {
    raise @expression.ParseError(
      "The -delete action automatically turns on -depth, but -prune does nothing when -depth is in effect.  If you want to carry on anyway, just explicitly use the -depth option.",
    )
  }
  if parser.files_from is Some(source) {
    if paths.get(0) is Some(first) {
      raise @expression.ParseError(
        "extra operand " +
        @quoting.locale_word(first) +
        "\nfind: file operands cannot be combined with -files0-from",
      )
    }
    let prompts = parser.actions.any(action => action is Exec(_, Confirm, ..))
    if source == "-" {
      if prompts {
        raise @expression.ParseError(
          "option -files0-from reading from standard input cannot be combined with -ok, -okdir",
        )
      }
      return walk_find(
        StartingPoints::from_reader(@stdio.stdin, "(standard input)"),
        parser,
        expression,
        outputs,
        debug~,
      )
    }
    let file = @fs.open(source, mode=ReadOnly) catch {
      err =>
        raise @expression.ParseError(
          "cannot open " +
          @quoting.locale_word(source) +
          " for reading: " +
          find_error_message(err),
        )
    }
    defer file.close()
    if prompts && root_list_is_stdin(source) {
      raise @expression.ParseError(
        "option -files0-from: standard input must not refer to the same file when combined with -ok, -okdir: " +
        @quoting.locale_word(source),
      )
    }
    walk_find(
      StartingPoints::from_reader(file, source),
      parser,
      expression,
      outputs,
      debug~,
    )
  } else {
    if paths.is_empty() {
      paths.push(".")
    }
    walk_find(Paths(paths.iter()), parser, expression, outputs, debug~)
  }
}

///|
pub async fn run_main() -> Unit {
  let outputs : FindOutputs = { files: [], }
  let failed = run_find(@env.args()[1:], outputs) catch {
    @expression.UnknownType(option, byte) => {
      @stdio.stderr.text.write("find: Unknown argument to \{option}: ")
      @stdio.stderr.write(Bytes::make(1, byte))
      @stdio.stderr.write(b"\n")
      true
    }
    @expression.ParseError(message) => {
      @stdio.stderr.text.write("find: \{message}\n")
      true
    }
    err => {
      @stdio.stderr.text.write("find: " + find_error_message(err) + "\n")
      true
    }
  }
  let write_failed = outputs.finish()
  if failed || write_failed {
    @env.exit(1)
  }
}
