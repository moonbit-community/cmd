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
  filesystems : @filesystem.Table
  mut numbers : FindMetadata[@filesystem.Numbers]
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
priv struct MetadataNeeds {
  identity : Bool
  inode : Bool
  mount : Bool
  size : Bool
  regular_size : Bool
  atime : Bool
  mtime : Bool
  ctime : Bool
}

///|
priv struct FindEvaluation {
  outputs : FindOutputs
  debug : FindDebug
  mut zone : @time_zone.Zone?
  batches : Map[Int32, FindBatch]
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
fn no_metadata_needs() -> MetadataNeeds {
  {
    identity: false,
    inode: false,
    mount: false,
    size: false,
    regular_size: false,
    atime: false,
    mtime: false,
    ctime: false,
  }
}

///|
fn merge_needs(left : MetadataNeeds, right : MetadataNeeds) -> MetadataNeeds {
  {
    identity: left.identity || right.identity,
    inode: left.inode || right.inode,
    mount: left.mount || right.mount,
    size: left.size || right.size,
    regular_size: left.regular_size || right.regular_size,
    atime: left.atime || right.atime,
    mtime: left.mtime || right.mtime,
    ctime: left.ctime || right.ctime,
  }
}

///|
fn Expression::metadata_needs(self : Expression) -> MetadataNeeds {
  let needs = no_metadata_needs()
  match self {
    SameFile(_) => { ..needs, identity: true, }
    Inode(_, _) => { ..needs, inode: true, }
    Filesystem(_, ..) => { ..needs, mount: true, }
    Empty => { ..needs, regular_size: true, }
    Size(_, _, _) => { ..needs, size: true, }
    Action(Write(_, Formatted(parts))) =>
      parts.fold(init=needs, (acc, part) => {
        match part {
          Field(Size, ..) => { ..acc, size: true, }
          Field(Inode, ..) => { ..acc, inode: true, }
          Field(Filesystem | Device, ..) => { ..acc, mount: true, }
          Field(Timestamp(AccessTime, _), ..) => { ..acc, atime: true, }
          Field(Timestamp(ModificationTime, _), ..) => { ..acc, mtime: true, }
          Field(Timestamp(StatusChangeTime, _), ..) => { ..acc, ctime: true, }
          _ => acc
        }
      })
    TimeAge(kind, _, ..) | Newer(kind, _, ..) =>
      match kind {
        AccessTime => { ..needs, atime: true, }
        ModificationTime => { ..needs, mtime: true, }
        StatusChangeTime => { ..needs, ctime: true, }
      }
    Used(_) => { ..needs, atime: true, ctime: true, }
    Not(inner) | Observed(inner, _) => inner.metadata_needs()
    And(left, right) | Or(left, right) | Comma(left, right) =>
      merge_needs(left.metadata_needs(), right.metadata_needs())
    _ => needs
  }
}

///|
priv suberror SkipEntry

///|
async fn Expression::evaluate(
  self : Expression,
  entry : Entry,
  context : FindEvaluation,
) -> (Bool, Bool) {
  if self.requires_stat(missing_kind=entry.kind is None) &&
    !entry.ensure_stat(context.debug.stat) {
    return (false, false)
  }
  match self {
    Observed(inner, predicate) => {
      let result = inner.evaluate(entry, context)
      predicate.record(result.0)
      result
    }
    SameFile(reference) =>
      match entry.identity {
        Available(id) => (id == reference, false)
        Unavailable(err) => {
          entry.metadata_error(err, "file identity")
          (false, false)
        }
        Unloaded => abort("identity was not loaded for -samefile")
      }
    Always(value) => (value, false)
    Name(glob, ..) => (glob.matches(base_name(entry.path)), false)
    Path(glob, ..) => (glob.matches(entry.path), false)
    Regex(pattern, ..) => (pattern.matches(entry.path), false)
    Kind(wanted) =>
      (entry.kind is Some(kind) && wanted.contains(kind_code(kind)), false)
    LinkName(pattern, ..) => {
      guard entry.kind == Some(SymLink) else { return (false, false) }
      match pattern {
        AnyTarget => (true, false)
        Never => (false, false)
        NeedsText => {
          entry.missing_link_text()
          // An unknown result must not enable actions under ! or -o.
          raise SkipEntry
        }
      }
    }
    Empty => (entry.is_empty(), false)
    Filesystem(name, ..) =>
      (entry.mount() is Some(mount) && mount.kind == name, false)
    Size(comparison, value, _) | Inode(comparison, value) => {
      let actual = if self is Size(_, _, unit) {
        guard entry.byte_size() is Some(bytes) else { return (false, false) }
        @expression.size_units(bytes, unit)
      } else {
        guard entry.inode() is Some(n) else { return (false, false) }
        n
      }
      let matched = match comparison {
        Exact => actual == value
        Less => actual < value
        Greater => actual > value
      }
      (matched, false)
    }
    TimeAge(kind, query, ..) => {
      guard entry.timestamp(kind) is Some(timestamp) else {
        return (false, false)
      }
      (query.matches(timestamp), false)
    }
    Newer(source_kind, reference, ..) => {
      guard entry.timestamp(source_kind) is Some(source) else {
        return (false, false)
      }
      (@fsops.compare_timestamps(source, reference) > 0, false)
    }
    Used(query) => {
      guard entry.timestamp(AccessTime) is Some(atime) &&
        entry.timestamp(StatusChangeTime) is Some(ctime) else {
        return (false, false)
      }
      (query.matches_used(atime, ctime), false)
    }
    Readable => (find_access(entry.path, 'r'), false)
    Writable => (find_access(entry.path, 'w'), false)
    Executable => (find_access(entry.path, 'x'), false)
    XKind(wanted) =>
      (entry.followed_kind_matches(wanted, context.debug.stat), false)
    Action(action) => (action.execute(entry, context), false)
    Prune => (true, true)
    Comma(left, right) => {
      let (_, left_prune) = left.evaluate(entry, context)
      let (value, right_prune) = right.evaluate(entry, context)
      (value, left_prune || right_prune)
    }
    Not(inner) => {
      let (matched, prune) = inner.evaluate(entry, context)
      (!matched, prune)
    }
    And(left, right) => {
      let (left_matched, left_prune) = left.evaluate(entry, context)
      if !left_matched {
        (false, left_prune)
      } else {
        let (right_matched, right_prune) = right.evaluate(entry, context)
        (right_matched, left_prune || right_prune)
      }
    }
    Or(left, right) => {
      let (left_matched, left_prune) = left.evaluate(entry, context)
      if left_matched {
        (true, left_prune)
      } else {
        let (right_matched, right_prune) = right.evaluate(entry, context)
        (right_matched, left_prune || right_prune)
      }
    }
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
    filesystems: @filesystem.Table::new(),
    explicit_depth: false,
    actions: [],
    files_from: None,
    path_exists: path => {
      @fs.exists(path) catch {
        @os_error.OSError(_) => false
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
    @stdio.stderr.write("cur_day_start = \{start}\n")
  }
  if args is ["--version" | "-version"] {
    @stdio.stdout.write("find \{MODULE_VERSION}\n")
    return false
  }
  if args is ["--help" | "-help"] {
    @stdio.stdout.write(metadata_help())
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
      @stdio.stderr.write("find: Unknown argument to \{option}: ")
      @stdio.stderr.write(Bytes::make(1, byte))
      @stdio.stderr.write(b"\n")
      true
    }
    @expression.ParseError(message) => {
      @stdio.stderr.write("find: \{message}\n")
      true
    }
    err => {
      @stdio.stderr.write("find: " + find_error_message(err) + "\n")
      true
    }
  }
  let write_failed = outputs.finish()
  if failed || write_failed {
    @env.exit(1)
  }
}
