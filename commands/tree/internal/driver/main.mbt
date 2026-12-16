///|
priv suberror TreeError {
  TreeError(String)
}

///|
priv struct TreeOptions {
  input : TreeInput
  mounts : @mountinfo.Table
  classify : Bool
  follow : Bool
  one_file_system : Bool
  inodes : Bool
  device : Bool
  gitignore : Bool
  info : Bool
  rule_files : Array[(@pattern.RuleFile, String)]
  date : DateDisplay?
  hyperlink : Hyperlink?
  all : Bool
  directories_only : Bool
  full_path : Bool
  order : @ordering.Sort
  group : @ordering.Group
  reverse : Bool
  no_indent : Bool
  ansi_lines : Bool
  charset : String?
  metadata_first : Bool
  no_links : Bool
  html_intro : String?
  html_outro : String?
  raw_names : Bool
  quote_names : Bool
  question_names : Bool
  name_locale : @textwidth.Profile
  level : Int32?
  no_report : Bool
  help : Bool
  version : Bool
  format : TreeFormat
  title : String
  includes : Array[@pattern.Pattern]
  excludes : Array[@pattern.Pattern]
  match_dirs : Bool
  ignore_case : Bool
  prune : Bool
  file_limit : Int32
  size_style : SizeStyle
  show_size : Bool
  disk_usage : Bool
  colors : TreeColors?
  html_colors : Bool
}

///|
#derive(Eq)
priv enum TreeFormat {
  Text
  Json
  Xml
  Html(String)
}

///|
#derive(Eq)
priv enum SizeStyle {
  ExactSize
  HumanSize
  SiSize
}

///|
priv enum TreeInput {
  Filesystem
  Listing(@listing.Format, links~ : Bool)
}

///|
priv struct TreeInvocation {
  options : TreeOptions
  roots : Array[String]
  output : String?
}

///|
priv struct TreeNode {
  name : String
  path : String
  kind : @fs.FileKind
  directory : Bool
  children : Array[TreeNode]
  numbers : FileNumbers
  mut size : Int64?
  time : Int64?
  info : Array[String]?
  detail : NodeDetail
}

///|
priv enum NodeDetail {
  Plain
  OpenError
  Missing
  Limited(Int32)
  Target(String)
  ListedContents
}

///|
priv struct TreeCounts {
  directories : Int32
  files : Int32
  size : Int64
  limited_child : Bool
}

///|
priv struct Entry {
  name : String
  path : String
  kind : @fs.FileKind
  directory : Bool
  info : Array[String]?
}

///|
priv enum TreeJob {
  Leave(String)
  Visit(Entry, String, Int32, @pattern.Rules, Array[TreeNode])
  Finish(TreeNode, String, Array[TreeNode])
}

///|
fn join_path(parent : String, child : String) -> String {
  if parent == "/" {
    "/" + child
  } else if parent == "." {
    "./" + child
  } else if parent == "" {
    child
  } else {
    parent + "/" + child
  }
}

///|
fn windows_root_length(chars : Array[Char]) -> Int32 {
  let separator = (c : Char) => c == '/' || c == '\\'
  if chars.length() >= 3 && chars[1] == ':' && separator(chars[2]) {
    return 3
  }
  if chars.length() < 2 || !separator(chars[0]) || !separator(chars[1]) {
    return 1
  }
  let device = chars.length() >= 4 &&
    (chars[2] == '?' || chars[2] == '.') &&
    separator(chars[3])
  let extended_unc = device &&
    chars.length() >= 8 &&
    String::from_array(chars[4:7]).to_upper() == "UNC" &&
    separator(chars[7])
  let mut offset = if extended_unc { 8 } else if device { 4 } else { 2 }
  let components = if device && !extended_unc { 1 } else { 2 }
  for _ in 0..<components {
    while offset < chars.length() && !separator(chars[offset]) {
      offset += 1
    }
    if offset < chars.length() {
      offset += 1
    }
  }
  offset
}

///|
fn trim_trailing_slashes(path : String) -> String {
  if path == "" {
    return path
  }
  let chars : Array[Char] = path.iter().collect()
  let mut end = chars.length()
  let windows = @async.platform is Windows
  let root_length = if windows { windows_root_length(chars) } else { 1 }
  while end > root_length &&
        (chars[end - 1] == '/' || (windows && chars[end - 1] == '\\')) {
    end -= 1
  }
  let out = StringBuilder()
  for index in 0..<end {
    out.write_char(chars[index])
  }
  out.to_string()
}

///|
fn parse_level(value : String) -> Int32 raise TreeError {
  let level = @string.parse_int(value) catch {
    _ => raise TreeError("invalid level: '\{value}'")
  }
  if level <= 0 {
    raise TreeError("Invalid level, must be greater than 0.")
  }
  level
}

///|
fn parse_file_limit(value : String) -> Int32 {
  let bytes = @utf8.encode(value)
  let mut index = 0
  while index < bytes.length() &&
        bytes[index] is (b' ' | b'\t' | b'\n' | b'\r' | 11 | 12) {
    index += 1
  }
  let negative = index < bytes.length() && bytes[index] == b'-'
  if index < bytes.length() && bytes[index] is (b'+' | b'-') {
    index += 1
  }
  let limit = if negative {
    9223372036854775808UL
  } else {
    9223372036854775807UL
  }
  let mut number = 0UL
  while index < bytes.length() && bytes[index] is (b'0'..<=b'9') {
    let digit = (bytes[index].to_int() - 48).to_uint64()
    number = if number > (limit - digit) / 10UL {
      limit
    } else {
      number * 10UL + digit
    }
    index += 1
  }
  if negative {
    -number.to_int()
  } else {
    number.to_int()
  }
}

///|
/// --opt-toggle affects following switches only. Some switches also set
/// another flag, so reducing occurrence counts would lose option order.
fn parse_switches(
  parsed : @cli.ParsedArgs,
) -> (Set[String], Array[(@pattern.RuleFile, String)]) {
  let gitfiles = parsed.values("gitfile").iter()
  let infofiles = parsed.values("infofile").iter()
  let rule_files = []
  let enabled : Set[String] = Set([])
  let mut toggle = false
  fn set(name : String, value : Bool) -> Unit {
    if value {
      enabled.insert(name)
    } else {
      enabled.remove(name)
    }
  }
  for name in parsed.order {
    match name {
      "opt-toggle" => toggle = !toggle
      "gitfile" => {
        rule_files.push((@pattern.Ignore, gitfiles.next().unwrap()))
        enabled.insert("gitignore")
      }
      "infofile" => {
        rule_files.push((@pattern.Info, infofiles.next().unwrap()))
        enabled.insert("info")
      }
      "timefmt" => enabled.insert("date")
      _ if parsed.occurrences[name][0] is None => {
        let on = !toggle || !enabled.contains(name)
        set(name, on)
        if name == "si" {
          set("human-readable", on)
        }
        if name is ("si" | "du" | "human-readable") {
          set("size", on)
        }
      }
      _ => ()
    }
  }
  (enabled, rule_files)
}

///|
fn parse_arguments(args : Array[String]) -> TreeInvocation raise {
  let nonempty_attached : ArrayView[String] = [
    "sort", "filelimit", "charset", "hintro", "houtro", "gitfile", "infofile", "timefmt",
    "scheme", "authority",
  ]
  let parsed = @cli.parse(args, option_specs(), nonempty_attached~) catch {
    @cli.CliError(kind=MissingOptionValue, option="output", ..) =>
      raise TreeError("Missing argument to -o option.")
    @cli.CliError(kind=MissingOptionValue, option="charset", ..) =>
      raise TreeError("Missing argument to --charset\n" + charset_help())
    @cli.CliError(kind=MissingOptionValue, option~, ..) if nonempty_attached.contains(
        option.trim_end(chars="=").to_owned(),
      ) => raise TreeError("Missing argument to --" + option)
    @cli.CliError(message~, ..) => raise TreeError(message)
  }
  let (enabled, rule_files) = parse_switches(parsed)
  if ["permissions", "owner", "group"].any(name => enabled.contains(name)) {
    raise TreeError("file mode and ownership metadata are unavailable")
  }
  if enabled.contains("rerun") && parsed.contains("level") {
    raise TreeError("recursive subtree reports are unavailable")
  }
  let mut level = None
  for value in parsed.values("level") {
    level = Some(parse_level(value))
  }
  let roots = if parsed.operands.is_empty() { ["."] } else { parsed.operands }
  let format = match parsed.last_occurrence(["json", "xml", "html"]) {
    Some("json") => Json
    Some("xml") => Xml
    Some("html") => Html(parsed.last_value("html").unwrap())
    _ => Text
  }
  let size_style = if enabled.contains("si") {
    SiSize
  } else if enabled.contains("human-readable") {
    HumanSize
  } else {
    ExactSize
  }
  let file_limit = match parsed.last_value("filelimit") {
    Some(value) => parse_file_limit(value)
    None => 0
  }
  let ignore_case = enabled.contains("ignore-case")
  let name_locale = @textwidth.current()
  let charset = match parsed.last_occurrence(["ibm-lines", "charset"]) {
    Some("ibm-lines") => Some("IBM437")
    Some(_) => parsed.last_value("charset")
    None =>
      match @env.get_env_var("TREE_CHARSET") {
        None if name_locale == Utf8 => Some("UTF-8")
        other => other
      }
  }
  let force_color = enabled.contains("color")
  let colors = if format == Text { tree_colors(force_color) } else { None }
  {
    options: {
      input: match parsed.last_occurrence(["fromfile", "fromtabfile"]) {
        Some(name) =>
          Listing(
            if name == "fromfile" {
              Paths
            } else {
              Tabs
            },
            links=enabled.contains("fflinks"),
          )
        None => Filesystem
      },
      hyperlink: if format == Text && enabled.contains("hyperlink") {
        let mut scheme = "file://"
        for value in parsed.values("scheme") {
          if value.contains(":") {
            scheme = value
          }
        }
        Some({ scheme, authority: parsed.last_value("authority"), })
      } else {
        None
      },
      gitignore: enabled.contains("gitignore"),
      info: enabled.contains("info"),
      rule_files,
      date: if enabled.contains("date") {
        Some({
          changed: parsed.contains("ctime-sort"),
          format: parsed.last_value("timefmt"),
          now: @env.now().reinterpret_as_int64() / 1000L,
          zone: None,
        })
      } else {
        None
      },
      mounts: @mountinfo.Table::new(),
      classify: enabled.contains("classify"),
      follow: enabled.contains("follow"),
      one_file_system: enabled.contains("one-file-system"),
      inodes: enabled.contains("inodes"),
      device: enabled.contains("device"),
      all: enabled.contains("all"),
      directories_only: enabled.contains("dirs-only"),
      full_path: enabled.contains("full-path"),
      order: sort_mode(parsed),
      group: match parsed.last_occurrence(["dirsfirst", "filesfirst"]) {
        Some("dirsfirst") => DirectoriesFirst
        Some("filesfirst") => FilesFirst
        _ => Mixed
      },
      reverse: enabled.contains("reverse"),
      no_indent: enabled.contains("no-indent"),
      ansi_lines: enabled.contains("ansi-lines"),
      charset,
      metadata_first: enabled.contains("metafirst"),
      no_links: enabled.contains("nolinks"),
      html_intro: parsed.last_value("hintro"),
      html_outro: parsed.last_value("houtro"),
      raw_names: enabled.contains("literal"),
      quote_names: enabled.contains("quote-name"),
      question_names: enabled.contains("question-marks"),
      name_locale,
      level,
      no_report: enabled.contains("noreport"),
      help: parsed.contains("help"),
      version: parsed.contains("version"),
      format,
      title: parsed.last_value("title").unwrap_or(DEFAULT_TITLE),
      includes: parsed
      .values("pattern")
      .map(value => @pattern.compile_pattern(value, ignore_case)),
      excludes: parsed
      .values("ignore")
      .map(value => @pattern.compile_pattern(value, ignore_case)),
      match_dirs: enabled.contains("matchdirs"),
      ignore_case,
      prune: enabled.contains("prune") && !enabled.contains("dirs-only"),
      file_limit,
      size_style,
      show_size: enabled.contains("size"),
      disk_usage: enabled.contains("du"),
      colors,
      html_colors: force_color && format is Html(_),
    },
    roots,
    output: parsed.last_value("output"),
  }
}

///|
async fn entry_kind(path : String) -> (@fs.FileKind, Bool) {
  let kind = @fs.kind(path, follow_symlink=false)
  let directory = kind == Directory ||
    (
      kind == SymLink &&
      ((@fs.kind(path, follow_symlink=true) == Directory) catch { _ => false })
    )
  (kind, directory)
}

///|
async fn collect_node(
  path : String,
  display_name : String,
  depth : Int32,
  options : TreeOptions,
  relative~ : String = "",
  rules~ : @pattern.Rules = @pattern.Rules::new(),
) -> TreeNode raise TreeError {
  let roots : Array[TreeNode] = []
  let (kind, directory) = entry_kind(path) catch {
    _ => raise TreeError("cannot access '\{path}'")
  }
  let mut root_device = None
  let root : Entry = { name: display_name, path, kind, directory, info: None, }
  let pending : Array[TreeJob] = [Visit(root, relative, depth, rules, roots)]
  let ancestors : Set[String] = Set([])
  while pending.pop() is Some(job) {
    match job {
      Leave(path) => ancestors.remove(path)
      Finish(node, relative, parent) => {
        let matched = options.match_dirs &&
          @pattern.matches_any(
            options.includes,
            relative,
            true,
            options.ignore_case,
          )
        sort_children(node.children, options)
        if options.prune &&
          !relative.is_empty() &&
          node.children.is_empty() &&
          !matched {
          ignore(parent.pop())
        } else if options.disk_usage {
          let mut total = node.size.unwrap_or(0L)
          for child in node.children {
            total += child.size.unwrap_or(0L)
          }
          node.size = Some(total)
        }
      }
      Visit(entry, relative, depth, inherited, parent) => {
        let { path, name, kind, directory, info, } = entry
        let mut descend = kind == Directory ||
          ((depth == 0 || options.follow) && directory)
        if options.follow && descend {
          let resolved = @fs.realpath(path) catch {
            _ => raise TreeError("cannot resolve '\{path}'")
          }
          if ancestors.contains(resolved) {
            descend = false
          } else {
            ancestors.insert(resolved)
            pending.push(Leave(resolved))
          }
        }
        if options.html_colors && kind == Regular {
          raise TreeError(
            "HTML executable color classification requires unavailable raw mode bits: '\{path}'",
          )
        }
        if options.colors is Some(colors) {
          require_color_kind(kind, colors)
        }
        let size = if options.show_size || options.disk_usage {
          Some(entry_size(path))
        } else {
          None
        }
        let accepted : Array[Entry] = []
        let mut rules = inherited
        let can_descend = match options.level {
          Some(limit) => depth < limit
          None => true
        }
        let (numbers, device) = options.entry_numbers(
          path,
          kind,
          root=depth == 0,
          descend=descend && can_descend,
        )
        if depth == 0 {
          root_device = device
        }
        if descend &&
          can_descend &&
          (!options.one_file_system || device == root_device) {
          let entries = @fswalk.read_directory(path) catch {
            _ => raise TreeError("cannot read directory '\{path}'")
          }
          rules = options.directory_rules(inherited, path, root=depth == 0)
          let matching_dir = options.match_dirs &&
            !relative.is_empty() &&
            @pattern.matches_any(
              options.includes,
              relative,
              true,
              options.ignore_case,
            )
          for entry in entries {
            if !options.all && entry.has_prefix(".") {
              continue
            }
            let entry_path = join_path(path, entry)
            let (kind, directory) = entry_kind(entry_path) catch {
              // A child may have disappeared since readdir, notably in /proc.
              @os_error.OSError(_) as error if error.is_ENOENT() => continue
              _ => raise TreeError("cannot access '\{entry_path}'")
            }
            if options.directories_only && !directory {
              continue
            }
            if @pattern.matches_any(
                options.excludes,
                entry,
                directory,
                options.ignore_case,
              ) {
              continue
            }
            if kind != Directory &&
              !matching_dir &&
              !options.includes.is_empty() &&
              !@pattern.matches_any(
                options.includes,
                entry,
                false,
                options.ignore_case,
              ) {
              continue
            }
            let (show, notes) = rules.select(
              entry_path,
              entry,
              directory,
              parent=path,
            )
            if show {
              accepted.push({
                name: entry,
                path: entry_path,
                kind,
                directory,
                info: notes,
              })
            }
          }
        }
        let limited = options.file_limit > 0 &&
          accepted.length() > options.file_limit
        let node : TreeNode = {
          name,
          path,
          kind,
          directory,
          children: [],
          numbers,
          size,
          info,
          time: if options.date is Some(date) {
            Some(entry_time(path, date.changed))
          } else {
            None
          },
          detail: if limited {
            Limited(accepted.length())
          } else if depth == 0 && !directory {
            OpenError
          } else {
            Plain
          },
        }
        parent.push(node)
        if descend &&
          (
            options.disk_usage ||
            (options.prune && !relative.is_empty()) ||
            (!limited && accepted.length() > 1 && options.order != Unsorted)
          ) {
          pending.push(Finish(node, relative, parent))
        }
        if !limited {
          for index = accepted.length() - 1; index >= 0; index = index - 1 {
            let child = accepted[index]
            let relative = if relative == "" {
              child.name
            } else {
              relative + "/" + child.name
            }
            pending.push(
              Visit(child, relative, depth + 1, rules, node.children),
            )
          }
        }
      }
    }
  }
  roots[0]
}

///|
fn node_counts(
  node : TreeNode,
  root~ : Bool = false,
  prune~ : Bool = false,
  disk_usage~ : Bool = false,
) -> TreeCounts {
  let mut directories = if node.directory { 1 } else { 0 }
  let mut files = if node.directory { 0 } else { 1 }
  if root && node.directory && node.children.is_empty() {
    directories = if node.detail is Limited(_) && !prune { 1 } else { 0 }
    if node.detail is Limited(_) && prune {
      files = 1
    }
  }
  let mut size = node.size.unwrap_or(0L)
  let mut limited_child = false
  let pending = node.children.copy()
  while pending.pop() is Some(child) {
    limited_child = limited_child || child.detail is Limited(_)
    if child.directory {
      directories += 1
    } else {
      files += 1
    }
    if !disk_usage {
      size += child.size.unwrap_or(0L)
    }
    for grandchild in child.children {
      pending.push(grandchild)
    }
  }
  { directories, files, size, limited_child, }
}

///|
fn node_label(node : TreeNode, options : TreeOptions, is_root : Bool) -> String {
  if is_root || options.full_path {
    node.path
  } else {
    node.name
  }
}

///|
fn write_report(
  counts : TreeCounts,
  output : StringBuilder,
  options : TreeOptions,
) -> Unit {
  let directory_word = if counts.directories == 1 {
    "directory"
  } else {
    "directories"
  }
  let file_word = if counts.files == 1 { "file" } else { "files" }
  if options.disk_usage {
    output.write_string(
      size_text(counts.size, options.size_style) +
      (if options.size_style == ExactSize { " bytes" } else { "" }) +
      " used in ",
    )
  }
  output.write_string("\{counts.directories} \{directory_word}")
  if !options.directories_only {
    output.write_string(", \{counts.files} \{file_word}")
  }
  output.write_char('\n')
}

///|
fn add_counts(left : TreeCounts, right : TreeCounts) -> TreeCounts {
  {
    directories: left.directories + right.directories,
    files: left.files + right.files,
    size: left.size + right.size,
    limited_child: left.limited_child || right.limited_child,
  }
}

///|
pub async fn run_main() -> Unit {
  let status = try {
    let invocation = parse_arguments(@env.args()[1:].to_owned())
    if invocation.options.help {
      @stdio.stdout.write(metadata_help())
      return
    }
    run(invocation)
  } catch {
    InvalidSort(value) => {
      @stdio.stderr.write(
        "tree: Sort type '" + value + "' not valid, should be one of: ",
      )
      @stdio.stdout.write("name,version,size,mtime,ctime,none\n")
      1
    }
    TreeError(message) => {
      @stdio.stderr.write("tree: \{message}\n")
      1
    }
    error => raise error
  }
  if status != 0 {
    @env.exit(status)
  }
}

///|
async fn run(invocation : TreeInvocation) -> Int32 {
  let rules = invocation.options.initial_rules()
  // Open before walking so a listing inside the requested directory is visible.
  match invocation.output {
    None =>
      emit(
        invocation,
        rules,
        TreeOutput::new(async fn(bytes) { @stdio.stdout.write(bytes) }),
      )
    Some(path) => {
      let file = @fs.open(
        path,
        mode=WriteOnly,
        create_mode=CreateOrTruncate,
        permission=0o666,
      ) catch {
        _ => raise TreeError("invalid filename '\{path}'")
      }
      defer file.close()
      emit(
        invocation,
        rules,
        TreeOutput::new(async fn(bytes) {
          file.write(bytes) catch {
            _ => raise TreeError("cannot write to '\{path}'")
          }
        }),
      )
    }
  }
}

///|
async fn emit(
  invocation : TreeInvocation,
  rules : @pattern.Rules,
  output : TreeOutput,
) -> Int32 {
  if invocation.options.version {
    output.write("tree \{MODULE_VERSION}\n")
    output.flush()
    return 0
  }
  let roots : Array[TreeNode] = []
  let mut failed = false
  for root in invocation.roots {
    let path = trim_trailing_slashes(root)
    let node = try {
      match invocation.options.input {
        Filesystem => collect_node(path, path, 0, invocation.options, rules~)
        Listing(format, links~) =>
          read_listing(path, format, links~, invocation.options, rules)
      }
    } catch {
      TreeError(message) => {
        @stdio.stderr.write("tree: \{message}\n")
        failed = true
        continue
      }
    }
    roots.push(node)
  }
  if failed {
    return 1
  }
  let mut counts : TreeCounts = {
    directories: 0,
    files: 0,
    size: 0L,
    limited_child: false,
  }
  let mut missing = false
  for root in roots {
    if root.detail is Missing {
      missing = true
      continue
    }
    counts = add_counts(
      counts,
      node_counts(
        root,
        root=invocation.options.input is Filesystem,
        prune=invocation.options.prune || invocation.options.disk_usage,
        disk_usage=invocation.options.disk_usage,
      ),
    )
  }
  match invocation.options.format {
    Text => {
      for root in roots {
        render_lines(
          root,
          invocation.options,
          output,
          to_file=invocation.output is Some(_),
        )
      }
      if !invocation.options.no_report {
        let report = StringBuilder()
        report.write_char('\n')
        write_report(counts, report, invocation.options)
        output.write(report.to_string())
      }
    }
    Xml => render_xml(roots, invocation.options, counts, output)
    Json => render_json(roots, invocation.options, counts, output)
    Html(_) => render_html(roots, invocation.options, counts, output)
  }
  output.flush()
  // tree 2.2.1 counts a nested file limit as an error only in its
  // ordinary traversal. Modes that collect the entire tree omit this error.
  let options = invocation.options
  if missing ||
    (
      counts.limited_child &&
      !(options.prune || options.disk_usage || options.match_dirs)
    ) {
    2
  } else {
    0
  }
}
