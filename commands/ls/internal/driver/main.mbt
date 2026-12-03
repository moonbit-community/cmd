///|
#derive(Eq)
priv enum SortMode {
  SortByName
  SortByTime
  SortBySize
  SortByExtension
  SortByVersion
  SortByWidth
  DirectoryOrder
}

///|
#derive(Eq)
priv enum LinkMode {
  NeverFollowLinks
  FollowCommandLineDirectories
  FollowCommandLineLinks
  FollowAllLinks
}

///|
priv struct Options {
  all : Bool
  almost_all : Bool
  directory : Bool
  indicator : IndicatorStyle
  ignore : Array[NamePattern]
  ignore_backups : Bool
  group_directories : Bool
  terminator : Byte
  recursive : Bool
  reverse : Bool
  sort : SortMode
  time : @fsops.TimestampKind
  links : LinkMode
  layout : Layout
  width : Int64
  tabsize : UInt64
  quoting : QuoteStyle
  hide_controls : Bool
  color : Bool
}

///|
priv struct Entry {
  name : String
  path : String
  kind : @fs.FileKind?
  timestamp : @fsops.FileTimestamp?
  size : Int64?
  display_width : Int32
  directory_for_sort : Bool
}

///|
fn join_path(parent : String, name : String) -> String {
  if parent == "/" {
    "/" + name
  } else {
    parent + "/" + name
  }
}

///|
fn c_locale_compare(left : String, right : String) -> Int32 {
  let left = @utf8.encode(left)
  let right = @utf8.encode(right)
  let shared = left.length().min(right.length())
  for index = 0; index < shared; index = index + 1 {
    if left[index] < right[index] {
      return -1
    }
    if left[index] > right[index] {
      return 1
    }
  }
  if left.length() < right.length() {
    -1
  } else if left.length() > right.length() {
    1
  } else {
    0
  }
}

///|
async fn displayed_kind(
  path : String,
  links : LinkMode,
  command_line : Bool,
) -> @fs.FileKind {
  let kind = @fs.kind(path, follow_symlink=false)
  if kind == SymLink {
    if links == FollowAllLinks ||
      (links == FollowCommandLineLinks && command_line) {
      // Explicit dereferencing must report dangling links and access failures.
      return @fs.kind(path, follow_symlink=true)
    }
    if links == FollowCommandLineDirectories && command_line {
      let target = @fs.kind(path, follow_symlink=true) catch {
        @os_error.OSError(_) as error if error.is_ENOENT() ||
          is_symlink_loop(error) => SymLink
        error => raise error
      }
      return if target == Directory { Directory } else { SymLink }
    }
  }
  kind
}

///|
fn is_symlink_loop(error : @os_error.OSError) -> Bool {
  match (@async.platform, error) {
    (Linux, @os_error.OSError(40, ..)) | (MacOS, @os_error.OSError(62, ..)) =>
      true
    _ => false
  }
}

///|
async fn indicator(
  path : String,
  kind : @fs.FileKind,
  style : IndicatorStyle,
) -> String {
  if style == NoIndicators {
    return ""
  }
  if style == DirectorySlashes {
    return if kind == Directory { "/" } else { "" }
  }
  match kind {
    Directory => "/"
    SymLink => "@"
    Pipe => "|"
    Socket => "="
    Regular => if style == Classify && @fs.can_execute(path) { "*" } else { "" }
    _ => ""
  }
}

///|
async fn read_entry(
  name : String,
  path : String,
  options : Options,
  command_line : Bool,
) -> Entry {
  let kind = displayed_kind(path, options.links, command_line)
  let follow = kind != SymLink
  let timestamp = if options.sort == SortByTime {
    Some(@fsops.read_file_timestamp(path, options.time, follow_symlink=follow))
  } else {
    None
  }
  let size = if options.sort == SortBySize &&
    !(kind == Directory && command_line && !options.directory) {
    if kind != Regular {
      raise @fsops.FsOpError(
        "-S is limited to sets of regular files: '\{path}'",
      )
    }
    let file = @fs.open(path, mode=ReadOnly)
    defer file.close()
    Some(file.size())
  } else {
    None
  }
  let display_width = if options.sort == SortByWidth {
    let (_, width, _) = quote_name(
      name,
      options.quoting,
      options.hide_controls,
      extra=if options.indicator is (Classify | FileTypes) {
        "=>@|"
      } else {
        ""
      },
    )
    width
  } else {
    0
  }
  let directory_for_sort = if kind == SymLink && options.group_directories {
    (@fs.kind(path) == Directory) catch {
      @os_error.OSError(_) as error if error.is_ENOENT() ||
        error.is_ENOTDIR() ||
        is_symlink_loop(error) => false
      error => raise error
    }
  } else {
    kind == Directory
  }
  {
    name,
    path,
    kind: Some(kind),
    timestamp,
    size,
    display_width,
    directory_for_sort,
  }
}

///|
fn compare_entries(left : Entry, right : Entry, options : Options) -> Int32 {
  if options.group_directories &&
    left.directory_for_sort != right.directory_for_sort {
    return if left.directory_for_sort { -1 } else { 1 }
  }
  let primary = match options.sort {
    SortByName => c_locale_compare(left.name, right.name)
    SortByExtension =>
      c_locale_compare(extension(left.name), extension(right.name))
    SortByVersion =>
      @filevercmp.compare(@utf8.encode(left.name), @utf8.encode(right.name))
    SortByWidth => left.display_width.compare(right.display_width)
    DirectoryOrder => return 0
    SortByTime =>
      match (left.timestamp, right.timestamp) {
        (Some(left), Some(right)) => -@fsops.compare_timestamps(left, right)
        (Some(_), None) => -1
        (None, Some(_)) => 1
        (None, None) => 0
      }
    SortBySize =>
      if left.size.unwrap_or(-1L) > right.size.unwrap_or(-1L) {
        -1
      } else if left.size.unwrap_or(-1L) < right.size.unwrap_or(-1L) {
        1
      } else {
        0
      }
  }
  let compared = if primary == 0 {
    c_locale_compare(left.name, right.name)
  } else {
    primary
  }
  if options.reverse {
    -compared
  } else {
    compared
  }
}

///|
async fn sorted_entries(
  path : String,
  options : Options,
  status : Ref[Int32],
) -> Array[Entry] {
  let names = @fs.readdir(
    path,
    include_hidden=true,
    include_special=options.all,
    sort=false,
  )
  if options.all {
    for special in [".", ".."] {
      if !names.contains(special) {
        names.push(special)
      }
    }
  }
  let entries : Array[Entry] = []
  for name in names {
    if (name.has_prefix(".") && !options.all && !options.almost_all) ||
      (options.ignore_backups && name.has_suffix("~")) ||
      options.ignore.any(pattern => pattern.matches(name)) {
      continue
    }
    let full_path = join_path(path, name)
    let entry = read_entry(name, full_path, options, false) catch {
      @fsops.FsOpError(_) as error => raise error
      error => {
        @stdio.stderr.write("ls: cannot access '\{full_path}': \{error}\n")
        status.val = status.val.max(1)
        let fallback_kind = try
          @fs.kind(full_path, follow_symlink=false)
        catch {
          _ => None
        } noraise {
          kind => Some(kind)
        }
        {
          name,
          path: full_path,
          kind: fallback_kind,
          timestamp: None,
          size: None,
          display_width: 0,
          directory_for_sort: fallback_kind == Some(Directory),
        }
      }
    }
    entries.push(entry)
  }
  if options.sort != DirectoryOrder {
    entries.sort_by((left, right) => compare_entries(left, right, options))
  }
  entries
}

///|
async fn print_entries(
  entries : Array[Entry],
  options : Options,
  palette : Palette?,
  used : Ref[Bool],
) -> Unit {
  let names : Array[DisplayName] = []
  let quoted_flags : Array[Bool] = []
  let mut some_quoted = false
  for entry in entries {
    let (text, width, quoted) = quote_name(
      entry.name,
      options.quoting,
      options.hide_controls,
      extra=if options.indicator is (Classify | FileTypes) {
        "=>@|"
      } else {
        ""
      },
    )
    let suffix = match entry.kind {
      Some(kind) => indicator(entry.path, kind, options.indicator)
      _ => ""
    }
    let color = match palette {
      Some(palette) => entry_color(entry, palette)
      None => None
    }
    names.push({
      text,
      width: width + suffix.length(),
      color,
      suffix,
      pad: false,
    })
    quoted_flags.push(quoted)
    some_quoted = some_quoted || quoted
  }
  if some_quoted &&
    options.width > 0 &&
    options.layout is (Columns | Across) &&
    options.quoting is (Shell | ShellEscape | CMaybe) {
    for index, name in names {
      if !quoted_flags[index] {
        names[index] = { ..name, width: name.width + 1, pad: true, }
      }
    }
  }
  write_layout(names, options, palette, used, async fn(bytes) {
    @stdio.stdout.write(bytes)
  })
}

///|
async fn print_directory(
  path : String,
  options : Options,
  show_header : Bool,
  printed_section : Ref[Bool],
  status : Ref[Int32],
  palette : Palette?,
  used : Ref[Bool],
) -> Array[String] {
  if show_header {
    if printed_section.val {
      @stdio.stdout.write("\n")
    }
    let (header, _, _) = quote_name(
      path,
      options.quoting,
      options.hide_controls,
      extra=":",
    )
    @stdio.stdout.write(header + ":\n")
  }
  printed_section.val = true
  let entries = sorted_entries(path, options, status)
  print_entries(entries, options, palette, used)
  let child_dirs : Array[String] = []
  for entry in entries {
    if options.recursive &&
      entry.kind == Some(Directory) &&
      entry.name != "." &&
      entry.name != ".." {
      child_dirs.push(entry.path)
    }
  }
  child_dirs
}

///|
fn parse_time(value : String) -> @fsops.TimestampKind raise @cli.CliError {
  match value {
    "atime" | "access" | "use" => AccessTime
    "ctime" | "status" => StatusChangeTime
    "mtime" | "modification" => ModificationTime
    _ =>
      raise @cli.CliError(
        kind=InvalidValue,
        option="time",
        message="invalid time selector",
      )
  }
}

///|
fn parse_arguments(
  args : ArrayView[String],
) -> @cli.ParsedArgs raise @cli.CliError {
  let normalized : Array[String] = []
  let mut options = true
  let mut value_next = false
  for arg in args {
    if value_next {
      normalized.push(arg)
      value_next = false
      continue
    }
    if options && arg == "--zero" {
      normalized.append([
        "--literal", "--show-control-chars", "--color=never", "-1", arg,
      ])
      continue
    }
    if arg == "--" {
      options = false
    }
    normalized.push(
      if options && arg == "--color" {
        "--color=always"
      } else if options && arg == "--quote-name" {
        "--quote"
      } else {
        arg
      },
    )
    if options {
      value_next = [
        "--width", "--tabsize", "--quoting-style", "--time", "--sort", "--ignore",
        "--hide", "--indicator-style", "--format",
      ].contains(arg)
      if arg.has_prefix("-") && !arg.has_prefix("--") {
        for offset in 1..<arg.length() {
          if arg[offset] is ('w' | 'T' | 'I') {
            value_next = offset + 1 == arg.length()
            break
          }
        }
      }
    }
  }
  @cli.parse(normalized[:], option_specs())
}

///|
fn ls_options(parsed : @cli.ParsedArgs) -> Options raise @cli.CliError {
  guard selected_layout(parsed) is Some(layout) else {
    raise @cli.CliError(
      kind=InvalidValue,
      option="-l",
      message="long format requires file modes, link counts and numeric owner and group IDs",
    )
  }
  if parsed.contains("inode") {
    raise @cli.CliError(
      kind=InvalidValue,
      option="--inode",
      message="numeric inode numbers are unavailable",
    )
  }
  if parsed.contains("size") {
    raise @cli.CliError(
      kind=InvalidValue,
      option="--size",
      message="allocated block counts are unavailable",
    )
  }
  let quoting = match
    parsed.last_occurrence(["escape", "literal", "quote", "quoting-style"]) {
    Some("escape") => Escape
    Some("literal") => Literal
    Some("quote") => CQuote
    Some("quoting-style") => {
      let value = parsed.last_value("quoting-style").unwrap()
      guard quote_style(value) is Some(style) else {
        raise @cli.CliError(
          kind=InvalidValue,
          option=value,
          message="invalid quoting style",
        )
      }
      style
    }
    _ =>
      quote_style(@env.get_env_var("QUOTING_STYLE").unwrap_or("literal")).unwrap_or(
        Literal,
      )
  }
  let color = match parsed.last_value("color") {
    None | Some("never") | Some("no") | Some("none") => false
    Some("always") | Some("yes") | Some("force") => true
    Some(value) =>
      raise @cli.CliError(
        kind=InvalidValue,
        option=value,
        message="color must be always or never; automatic terminal detection is unavailable",
      )
  }
  let (width, _) = dimension(
    parsed,
    "width",
    "COLUMNS",
    80UL,
    layout != Lines || color,
  )
  let (tabsize, _) = dimension(
    parsed,
    "tabsize",
    "TABSIZE",
    8UL,
    layout != Lines,
  )
  let selected_time = match
    parsed.last_occurrence(["access-time", "change-time", "time"]) {
    Some("access-time") => @fsops.TimestampKind::AccessTime
    Some("change-time") => @fsops.TimestampKind::StatusChangeTime
    Some("time") => parse_time(parsed.last_value("time").unwrap())
    _ => @fsops.TimestampKind::ModificationTime
  }
  let indicator = selected_indicator(parsed)
  let links = match
    parsed.last_occurrence([
      "dereference-command-line", "dereference", "no-dereference", "dereference-command-line-symlink-to-dir",
    ]) {
    Some("dereference") => FollowAllLinks
    Some("dereference-command-line") => FollowCommandLineLinks
    Some("no-dereference") => NeverFollowLinks
    Some("dereference-command-line-symlink-to-dir") =>
      FollowCommandLineDirectories
    _ =>
      if parsed.contains("directory") || indicator == Classify {
        NeverFollowLinks
      } else {
        FollowCommandLineDirectories
      }
  }
  let sort = selected_sort(parsed)
  let visibility = parsed.last_occurrence(["all", "almost-all", "unsorted-all"])
  let ignore = parsed.values("ignore").map(NamePattern::compile)
  if visibility is None {
    ignore.append(parsed.values("hide").map(NamePattern::compile))
  }
  {
    all: visibility is Some("all" | "unsorted-all"),
    almost_all: visibility == Some("almost-all"),
    directory: parsed.contains("directory"),
    indicator,
    ignore,
    ignore_backups: parsed.contains("ignore-backups"),
    terminator: if parsed.contains("zero") {
      b'\x00'
    } else {
      b'\n'
    },
    group_directories: sort != DirectoryOrder &&
    parsed.contains("group-directories-first"),
    recursive: parsed.contains("recursive"),
    reverse: parsed.contains("reverse"),
    sort,
    time: selected_time,
    links,
    layout,
    width: width.reinterpret_as_int64(),
    tabsize,
    quoting,
    hide_controls: parsed.last_occurrence([
      "hide-control-chars", "show-control-chars",
    ]) ==
    Some("hide-control-chars"),
    color,
  }
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args.length() == 1 && metadata_args[0] == "--version" {
    @stdio.stdout.write("ls \{MODULE_VERSION}\n")
    return
  }
  let parsed = parse_arguments(@env.args()[1:]) catch {
    @cli.CliError(option~, message~, ..) => {
      @stdio.stderr.write("ls: \{message}: '\{option}'\n")
      @env.exit(2)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.write(metadata_help())
    return
  }
  if invalid_display_option(parsed) is Some((message, status)) {
    @stdio.stderr.write(message)
    @env.exit(status)
    return
  }
  let mut options = ls_options(parsed) catch {
    @cli.CliError(option~, message~, ..) => {
      @stdio.stderr.write("ls: \{message}: '\{option}'\n")
      @env.exit(2)
      return
    }
  }
  for
    (option, env, default, needed) in [
      ("width", "COLUMNS", 80UL, options.layout != Lines || options.color),
      ("tabsize", "TABSIZE", 8UL, options.layout != Lines),
    ] {
    let (_, warning) = dimension(parsed, option, env, default, needed) catch {
      _ => (default, None)
    }
    if warning is Some(warning) {
      @stdio.stderr.write(warning)
    }
  }
  if parsed.last_occurrence(["escape", "literal", "quote", "quoting-style"])
    is None &&
    @env.get_env_var("QUOTING_STYLE") is Some(value) &&
    quote_style(value) is None {
    @stdio.stderr.write(
      "ls: ignoring invalid value of environment variable QUOTING_STYLE: " +
      @quoting.locale_quote(@utf8.encode(value)[:]) +
      "\n",
    )
  }
  let (palette, color_warning) = color_palette(options.color)
  @stdio.stderr.write(color_warning)
  if palette is Some(_) {
    options = { ..options, tabsize: 0UL, }
  }
  let used_color = Ref(false)
  let operands = parsed.operands
  let paths = if operands.is_empty() { ["."] } else { operands }
  let status = Ref(0)
  let directories : Array[Entry] = []
  let files : Array[Entry] = []
  for path in paths {
    let entry = read_entry(path, path, options, true) catch {
      err => {
        @stdio.stderr.write("ls: cannot access '\{path}': \{err}\n")
        status.val = 2
        continue
      }
    }
    if entry.kind == Some(Directory) && !options.directory {
      directories.push(entry)
    } else {
      files.push(entry)
    }
  }
  if options.sort != DirectoryOrder {
    files.sort_by((left, right) => compare_entries(left, right, options))
  }
  if options.sort == SortBySize && directories.length() > 1 {
    @stdio.stderr.write(
      "ls: -S cannot sort multiple directory operands without directory size metadata\n",
    )
    @env.exit(2)
    return
  }
  if options.sort != DirectoryOrder {
    directories.sort_by((left, right) => compare_entries(left, right, options))
  }
  print_entries(files, options, palette, used_color) catch {
    @fsops.FsOpError(message) => {
      @stdio.stderr.write("ls: \{message}\n")
      @env.exit(2)
      return
    }
    err => {
      @stdio.stderr.write("ls: \{err}\n")
      @env.exit(2)
      return
    }
  }
  let printed_section = Ref(!files.is_empty())
  let show_top_header = paths.length() > 1 || options.recursive
  for directory in directories {
    let pending : Array[(String, Array[String])] = [(directory.path, [])]
    let mut first = true
    while pending.pop() is Some((path, ancestors)) {
      let real = @fs.realpath(path) catch {
        err => {
          @stdio.stderr.write("ls: cannot resolve '\{path}': \{err}\n")
          status.val = 2
          continue
        }
      }
      if ancestors.contains(real) {
        @stdio.stderr.write("ls: recursive symbolic-link cycle at '\{path}'\n")
        status.val = 2
        continue
      }
      let next_ancestors = ancestors.copy()
      next_ancestors.push(real)
      let children = print_directory(
        path,
        options,
        show_top_header || !first,
        printed_section,
        status,
        palette,
        used_color,
      ) catch {
        @fsops.FsOpError(message) => {
          @stdio.stderr.write("ls: \{message}\n")
          status.val = 2
          first = false
          continue
        }
        err => {
          @stdio.stderr.write("ls: cannot open '\{path}': \{err}\n")
          status.val = 2
          first = false
          continue
        }
      }
      let mut index = children.length()
      while index > 0 {
        index -= 1
        pending.push((children[index], next_ancestors.copy()))
      }
      first = false
      if !options.recursive {
        pending.clear()
      }
    }
  }
  if used_color.val &&
    palette is Some(palette) &&
    !(palette.codes["lc"] == b"\x1b[" && palette.codes["rc"] == b"m") {
    @stdio.stdout.write(palette.codes["lc"] + palette.codes["rc"])
  }
  if status.val != 0 {
    @env.exit(status.val)
  }
}
