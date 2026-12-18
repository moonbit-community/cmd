///|
fn diagnostic(error : Error) -> String {
  match error {
    Failure(message) =>
      "Failure(" +
      message.strip_prefix("internal/driver/").unwrap_or(message[:]).to_owned() +
      ")"
    _ => error.to_string()
  }
}

///|
async fn source(path : String) -> Bytes {
  if path == "-" {
    @stdio.stdin.read_all()
  } else {
    @fs.read_binary(path)
  }
}

///|
priv suberror DiffError {
  DiffError(String)
}

///|
#derive(Eq)
priv enum Style {
  Normal
  Unified
  Context
  SideBySide
  Merged
  Script(@compare.ScriptFormat)
}

///|
priv struct DiffSettings {
  comparison : @compare.CompareOptions
  brief : Bool
  report_identical : Bool
  text : Bool
  style : Style
  horizon : Int32
  minimal : Bool
  speed_large_files : Bool
  context : Int32
  function_pattern : @compare.LinePattern?
  merge : @compare.MergeFormats?
  mut colors : ColorRequest
  output : OutputMode
  width : Int64
  common : @compare.CommonLines
  labels : Array[String]
  recursive : Bool
  follow_links : Bool
  exclusions : @fswalk.Exclusions
  name_case : @textwidth.Profile?
  starting_file : Bytes?
  new_file : Bool
  unidirectional : Bool
  command : String
}

///|
fn DiffSettings::shows_common(self : DiffSettings) -> Bool {
  match self.merge {
    Some(formats) => formats.shows_common
    None => self.style is SideBySide && self.common != Omit
  }
}

///|
priv struct Comparison {
  left : InputPath
  right : InputPath
  parent : String?
  left_present : Bool
  right_present : Bool
  left_ancestors : Array[String]
  right_ancestors : Array[String]
}

///|
fn option_takes_next(arg : String) -> Bool {
  if arg.has_prefix("--") {
    return merge_option(arg[2:]) ||
      arg
      is ("--label"
      | "--palette"
      | "--tabsize"
      | "--width"
      | "--ignore-matching-lines"
      | "--show-function-line"
      | "--horizon-lines"
      | "--exclude"
      | "--exclude-from"
      | "--from-file"
      | "--to-file"
      | "--starting-file")
  }
  if arg.has_prefix("-") {
    for i in 1..<arg.length() {
      if arg[i] is ('U' | 'C' | 'D' | 'F' | 'I' | 'L' | 'W' | 'x' | 'X' | 'S') {
        return i + 1 == arg.length()
      }
    }
  }
  false
}

///|
fn command_prefix(args : ArrayView[String]) -> String {
  let out = StringBuilder()
  out.write_string("diff")
  let mut options = true
  let mut value = false
  for arg in args {
    if value {
      out.write_string(" " + @quoting.shell_word(arg))
      value = false
    } else if options && arg == "--" {
      out.write_string(" --")
      options = false
    } else if options && arg != "-" && arg.has_prefix("-") {
      out.write_string(" " + @quoting.shell_word(arg))
      value = option_takes_next(arg)
    }
  }
  out.to_string()
}

///|
fn separator(char : UInt16) -> Bool {
  char.to_int() == 47 || (@async.platform is Windows && char.to_int() == 92)
}

///|
fn path_parts(path : String) -> (String, String) {
  let mut last = -1
  for i in 0..<path.length() {
    if separator(path[i]) {
      last = i
    }
  }
  if last < 0 {
    (".", path)
  } else {
    (
      if last == 0 {
        path[0:1].to_owned()
      } else {
        path[:last].to_owned()
      },
      path[last + 1:].to_owned(),
    )
  }
}

///|
fn join_path(parent : String, name : String) -> String {
  parent + (if parent.has_suffix("/") { "" } else { "/" }) + name
}

///|
fn kind_name(kind : @fs.FileKind) -> String {
  match kind {
    Directory => "a directory"
    Regular => "a regular file"
    Pipe => "a fifo"
    Socket => "a socket"
    CharDevice => "a character special file"
    BlockDevice => "a block special file"
    SymLink => "a symbolic link"
    Console => "a character special file"
    _ => "an unknown file type"
  }
}

///|
fn DiffSettings::display_name(
  self : DiffSettings,
  side : Int32,
  input : InputPath,
) -> String {
  self.labels.get(side).unwrap_or_else(() => @quoting.shell_name(input.name))
}

///|
async fn DiffSettings::identical(
  self : DiffSettings,
  left : String,
  right : String,
) -> Int32 {
  if self.report_identical {
    self.output.message("Files \{left} and \{right} are identical\n")
  }
  0
}

///|
async fn compare_files(
  task : Comparison,
  settings : DiffSettings,
  missing_left : Bool,
  missing_right : Bool,
) -> Int32 {
  let display_left = settings.display_name(0, task.left)
  let display_right = settings.display_name(1, task.right)
  let same_path = task.left.path == task.right.path &&
    !missing_left &&
    !missing_right
  let show_common = settings.shows_common() && !settings.brief
  if same_path && !show_common {
    return settings.identical(display_left, display_right)
  }
  let a = if missing_left { b"" } else { source(task.left.path) }
  let b = if missing_right {
    b""
  } else if same_path {
    a
  } else {
    source(task.right.path)
  }
  let identical = a == b
  let ed = settings.style is Script(Ed) && !settings.brief
  let binary = (!identical || ed || show_common) &&
    !settings.text &&
    (a.find(b"\x00") is Some(_) || b.find(b"\x00") is Some(_))
  let incomplete = ed &&
    !binary &&
    (
      (!a.is_empty() && !a.has_suffix(b"\n")) ||
      (!b.is_empty() && !b.has_suffix(b"\n"))
    )
  async fn newline_errors() -> Int32 {
    for (bytes, name) in [(a, display_left), (b, display_right)] {
      if !bytes.is_empty() && !bytes.has_suffix(b"\n") {
        @stdio.stderr.text.write("diff: \{name}: No newline at end of file\n\n")
      }
    }
    2
  }
  let left = if !binary && (!identical || show_common) {
    @compare.lines(a)
  } else {
    []
  }
  let right = if identical {
    left
  } else if !binary {
    @compare.lines(b)
  } else {
    []
  }
  let script = if identical || binary {
    @compare.EditScript::{ changes: [], prefix: 0, }
  } else {
    @compare.edit_script(
      left,
      right,
      options=settings.comparison,
      context=settings.horizon,
      minimal=settings.minimal,
      speed_large_files=settings.speed_large_files,
    )
  }
  let changes = script.changes
  let differs = if binary {
    !identical
  } else {
    changes.iter().any(edit => @compare.meaningful(edit, settings.comparison))
  }
  if !differs && (!show_common || binary) {
    if incomplete {
      return newline_errors()
    }
    return settings.identical(display_left, display_right)
  }
  if settings.brief || binary {
    let word = if settings.brief { "Files" } else { "Binary files" }
    settings.output.message(
      "\{word} \{display_left} and \{display_right} differ\n",
    )
    return 1
  }
  let colors = if settings.merge is Some(_) &&
    left.is_empty() &&
    right.is_empty() {
    None
  } else {
    settings.output_colors()
  }
  let context_format = settings.style is Context
  let patch = if settings.style is (Unified | Context) {
    let left_header = match settings.labels.get(0) {
      Some(label) => label
      None => header(task.left, context_format, missing=missing_left)
    }
    let right_header = match settings.labels.get(1) {
      Some(label) => label
      None => header(task.right, context_format, missing=missing_right)
    }
    @compare.unified(
      changes,
      settings.context,
      @bytere.argument(left_header),
      @bytere.argument(right_header),
      function_lines?=settings.function_pattern.map(pattern => (left, pattern)),
      context_format~,
      colors?,
      options=settings.comparison,
      offset=script.prefix,
    )
  } else if settings.merge is Some(formats) {
    formats.render(left, right, script, options=settings.comparison)
  } else if settings.style is SideBySide {
    @compare.side_by_side(
      left,
      right,
      script,
      width=settings.width,
      colors?,
      common=settings.common,
      options=settings.comparison,
    )
  } else if settings.style is Script(format) {
    @compare.script_output(
      changes,
      format,
      options=settings.comparison,
      offset=script.prefix,
    )
  } else {
    @compare.normal(
      changes,
      colors?,
      options=settings.comparison,
      offset=script.prefix,
    )
  }
  settings.write_patch(task, patch)
  if !differs {
    return settings.identical(display_left, display_right)
  }
  if incomplete {
    newline_errors()
  } else {
    1
  }
}

///|
async fn report_types(
  task : Comparison,
  settings : DiffSettings,
  left : @fs.FileKind,
  right : @fs.FileKind,
) -> Int32 {
  let display_left = settings.display_name(0, task.left)
  let display_right = settings.display_name(1, task.right)
  let left_type = file_type_name(task.left, left)
  let right_type = file_type_name(task.right, right)
  settings.output.message(
    "File \{display_left} is \{left_type} while file \{display_right} is \{right_type}\n",
  )
  1
}

///|
async fn compare_path(
  task : Comparison,
  settings : DiffSettings,
  pending : Array[Comparison],
  left_info : InputStatus,
  right_info : InputStatus,
) -> Int32 {
  let allow_left = settings.new_file || settings.unidirectional
  let allow_right = settings.new_file
  if task.parent is Some(parent) &&
    (
      (!task.left_present && !allow_left) ||
      (!task.right_present && !allow_right)
    ) {
    let (_, name) = path_parts(
      if !task.left_present {
        task.right.name
      } else {
        task.left.name
      },
    )
    settings.output.message(
      "Only in " +
      @quoting.shell_name(parent) +
      ": " +
      @quoting.shell_name(name) +
      "\n",
    )
    return 1
  }
  let left_error = left_info.problem(allow_left && !(right_info is Absent(_)))
  let right_error = right_info.problem(allow_right && !(left_info is Absent(_)))
  if left_error is Some(reason) && task.left_present {
    report_input_error(task.left.name, reason)
  }
  if right_error is Some(reason) && task.right_present {
    report_input_error(task.right.name, reason)
  }
  if left_error is Some(_) || right_error is Some(_) {
    return 2
  }
  let left = left_info.kind()
  let right = right_info.kind()
  match (left, right) {
    (None, Some(SymLink)) => {
      if task.parent is None {
        report_input_error(task.right.name, "Too many levels of symbolic links")
      } else {
        report_input_error(task.left.name, "No such file or directory")
      }
      return 2
    }
    (Some(SymLink), None) => {
      report_input_error(task.right.name, "No such file or directory")
      return 2
    }
    (Some(SymLink), Some(SymLink)) => return compare_links(task, settings)
    (Some(SymLink), Some(b)) => return report_types(task, settings, SymLink, b)
    (Some(a), Some(SymLink)) => return report_types(task, settings, a, SymLink)
    _ => ()
  }
  let left_kind = left.unwrap_or(
    if right == Some(Directory) {
      Directory
    } else {
      Regular
    },
  )
  let right_kind = right.unwrap_or(
    if left == Some(Directory) {
      Directory
    } else {
      Regular
    },
  )
  if task.parent is Some(_) && left_kind != right_kind {
    return report_types(task, settings, left_kind, right_kind)
  }
  if left_kind != Directory {
    if task.parent is Some(_) {
      match left_kind {
        Pipe | Socket | Unknown =>
          return report_types(task, settings, left_kind, right_kind)
        CharDevice | BlockDevice => {
          if @fs.realpath(task.left.path) == @fs.realpath(task.right.path) {
            return 0
          }
          raise DiffError(
            "unsupported capability: directory device-number comparison",
          )
        }
        _ => ()
      }
    }
    return compare_files(task, settings, left is None, right is None)
  }
  let left_real = if left is Some(_) {
    Some(@fs.realpath(task.left.path))
  } else {
    None
  }
  let right_real = if right is None {
    None
  } else if task.left.path == task.right.path {
    left_real
  } else {
    Some(@fs.realpath(task.right.path))
  }
  if left_real is Some(real) &&
    right_real == Some(real) &&
    !settings.shows_common() {
    return 0
  }
  if settings.merge is Some(_) {
    raise DiffError("-D option not supported with directories")
  }
  if task.parent is Some(_) && !settings.recursive {
    settings.output.message(
      "Common subdirectories: " +
      @quoting.shell_name(task.left.name) +
      " and " +
      @quoting.shell_name(task.right.name) +
      "\n",
    )
    return 0
  }
  let left_ancestors = task.left_ancestors.copy()
  let right_ancestors = task.right_ancestors.copy()
  if left_real is Some(real) {
    if left_ancestors.contains(real) {
      raise DiffError(
        @quoting.shell_name(task.left.name) + ": recursive directory loop",
      )
    }
    left_ancestors.push(real)
  }
  if right_real is Some(real) {
    if right_ancestors.contains(real) {
      raise DiffError(
        @quoting.shell_name(task.right.name) + ": recursive directory loop",
      )
    }
    right_ancestors.push(real)
  }
  let start = if task.parent is Some(_) { None } else { settings.starting_file }
  let left_names = if left is Some(_) {
    directory_names(task.left.path, settings, start)
  } else {
    []
  }
  // Identically spelled directory operands share a directory handle in GNU
  // diff. When common output is requested, the first scan consumes its entries.
  let right_names = if right is Some(_) &&
    (left is None || task.left.path != task.right.path) {
    directory_names(task.right.path, settings, start)
  } else {
    []
  }
  let pairs = match_directory_names(left_names, right_names)
  for pair in pairs.rev_iter() {
    let (left_name, right_name, left_present, right_present) = match pair {
      Both(a, b) => (a, b, true, true)
      Left(a) => (a, a, true, false)
      Right(b) => (b, b, false, true)
    }
    pending.push({
      left: task.left.child(left_name),
      right: task.right.child(right_name),
      parent: Some(if left_present { task.left.name } else { task.right.name }),
      left_present,
      right_present,
      left_ancestors,
      right_ancestors,
    })
  }
  0
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let normalized : Array[String] = []
  let mut options = true
  let mut value_next = false
  for arg in args {
    if value_next {
      normalized.push(arg)
      value_next = false
      continue
    }
    if arg == "--" {
      options = false
    }
    if options &&
      ["--unified-lines", "--context-lines"].any(name => {
        arg == name || arg.has_prefix(name + "=")
      }) {
      raise @args.CliError::CliError(
        kind=UnknownOption,
        option=arg,
        message="unknown option",
      )
    }
    if options && arg.has_prefix("--unified=") {
      normalized.push("-U" + arg[10:].to_owned())
    } else if options && arg.has_prefix("--context=") {
      normalized.push("-C" + arg[10:].to_owned())
    } else {
      normalized.push(arg)
    }
    if options {
      value_next = option_takes_next(arg)
    }
  }
  let parsed = @args.parse(normalized, option_specs()) catch {
    CliError(kind=UnexpectedOptionValue, option~, ..) =>
      raise usage_error("option '--\{option}' doesn't allow an argument")
    CliError(kind=MissingOptionValue, option~, ..) if option
      is ("tabsize" | "horizon-lines" | "from-file" | "to-file") =>
      raise usage_error("option '--\{option}' requires an argument")
    CliError(kind=MissingOptionValue, option~, ..) if option
      is ("label"
      | "palette"
      | "exclude"
      | "exclude-from"
      | "starting-file"
      | "width"
      | "ignore-matching-lines"
      | "show-function-line") ||
      merge_option(option[:]) => {
      let arg = normalized.last().unwrap()
      if arg.has_prefix("--") {
        raise usage_error("option '\{arg}' requires an argument")
      }
      raise usage_error(
        "option requires an argument -- '" +
        arg[arg.length() - 1:].to_owned() +
        "'",
      )
    }
    err => raise err
  }
  let excludes = parsed.values("exclude").iter()
  let exclude_files = parsed.values("exclude-from").iter()
  let starts = parsed.values("starting-file").iter()
  let from_values = parsed.values("from-file").iter()
  let to_values = parsed.values("to-file").iter()
  let fixed : Map[String, String] = Map([])
  let exclusions = @fswalk.Exclusions::new()
  let profile = @textwidth.current()
  let mut name_case : @textwidth.Profile? = None
  let mut starting_file : String? = None
  let tab_values = parsed.values("tabsize").iter()
  let widths = parsed.values("width").iter()
  let ignore_values = parsed.values("ignore-matching-lines").iter()
  let function_values = parsed.values("show-function-line").iter()
  let label_values = parsed.values("label").iter()
  let labels : Array[String] = []
  let colors = parsed.occurrences.get("color").unwrap_or([]).iter()
  let mut use_color = false
  let ignored = LinePatterns::new(profile)
  let functions = LinePatterns::new(profile)
  let formats : Map[String, String] = Map([])
  let format_values : Map[String, Iter[String]] = Map([])
  for name, _ in parsed.occurrences {
    if merge_option(name[:]) {
      format_values[name] = parsed.values(name).iter()
    }
  }
  let horizon_values = parsed.values("horizon-lines").iter()
  let mut tabsize : Int64? = None
  let mut width : Int64? = None
  let mut horizon = 0
  let mut style : Style? = None
  for mode in parsed.order {
    let next : Style = match mode {
      "color" => {
        let when = colors.next().unwrap().unwrap_or("auto")
        use_color = match when {
          "always" => true
          "never" => false
          "auto" =>
            @env.get_env_var("TERM") != Some("dumb") &&
            @platform.terminal_output_enabled(IfTerminal, Stdout)
          _ => raise usage_error("invalid color " + @quoting.locale_word(when))
        }
        continue
      }
      "label" => {
        if labels.length() == 2 {
          raise DiffError("too many file label options")
        }
        labels.push(label_values.next().unwrap())
        continue
      }
      name if merge_option(name[:]) => {
        set_format(formats, name, format_values[name].next().unwrap())
        Merged
      }
      "ignore-matching-lines" => {
        ignored.add(ignore_values.next().unwrap())
        continue
      }
      "show-function-line" => {
        functions.add(function_values.next().unwrap())
        continue
      }
      "show-c-function" => {
        functions.add("^[[:alpha:]$_]")
        continue
      }
      "help" => {
        @stdio.stdout.text.write(metadata_help())
        return 0
      }
      "version" => {
        @stdio.stdout.text.write("diff \{MODULE_VERSION}\n")
        return 0
      }
      "tabsize" => {
        let raw = tab_values.next().unwrap()
        guard decimal_argument(raw) is Some(n) &&
          n > 0 &&
          n <= 9223372036854775804L else {
          raise usage_error("invalid tabsize " + @quoting.locale_word(raw))
        }
        if tabsize is Some(old) && old != n {
          raise DiffError("conflicting tabsize options")
        }
        tabsize = Some(n)
        continue
      }
      "width" => {
        let raw = widths.next().unwrap()
        guard decimal_argument(raw) is Some(n) && n > 0 else {
          raise usage_error("invalid width " + @quoting.locale_word(raw))
        }
        if width is Some(old) && old != n {
          raise DiffError("conflicting width options")
        }
        width = Some(n)
        continue
      }
      "horizon-lines" => {
        let raw = horizon_values.next().unwrap()
        guard decimal_argument(raw) is Some(n) else {
          raise usage_error(
            "invalid horizon length " + @quoting.locale_word(raw),
          )
        }
        horizon = horizon.max(n.min(2147483647L).to_int())
        continue
      }
      "ignore-file-name-case" | "no-ignore-file-name-case" => {
        name_case = if mode == "ignore-file-name-case" {
          Some(profile)
        } else {
          None
        }
        continue
      }
      "exclude" => {
        exclusions.add(
          @utf8.encode(excludes.next().unwrap()),
          insensitive=name_case is Some(_),
        )
        continue
      }
      "exclude-from" => {
        let path = exclude_files.next().unwrap()
        exclusions.read_file(path, insensitive=name_case is Some(_)) catch {
          @fswalk.ExcludeFileError(reason) =>
            raise DiffError(path + ": " + reason)
        }
        continue
      }
      "starting-file" => {
        let value = starts.next().unwrap()
        if starting_file is Some(old) && old != value {
          raise usage_error(
            "conflicting -S option value " + @quoting.locale_word(value),
          )
        }
        starting_file = Some(value)
        continue
      }
      "from-file" | "to-file" => {
        let value = if mode == "from-file" {
          from_values.next().unwrap()
        } else {
          to_values.next().unwrap()
        }
        if fixed.get(mode) is Some(previous) && previous != value {
          raise usage_error(
            "conflicting --" +
            mode +
            " option value " +
            @quoting.locale_word(value),
          )
        }
        fixed[mode] = value
        continue
      }
      "normal" => Normal
      "side-by-side" => SideBySide
      "unified" | "unified-lines" => Unified
      "context" | "context-lines" => Context
      "ed" => Script(Ed)
      "rcs" => Script(Rcs)
      _ => continue
    }
    if style is Some(previous) && previous != next {
      raise usage_error("conflicting output style options")
    }
    style = Some(next)
  }
  let names = parsed.operands
  let function_pattern = functions.combined()
  let ignored = ignored.combined()
  let style = style.unwrap_or(
    if parsed.contains("show-c-function") {
      Context
    } else {
      Normal
    },
  )
  let context = @string.parse_int(
    parsed
    .last_value(
      if style is Context {
        "context-lines"
      } else {
        "unified-lines"
      },
    )
    .unwrap_or("3"),
  )
  guard context >= 0 && context <= 1000000 else {
    fail("context must be between 0 and 1000000")
  }
  let settings : DiffSettings = {
    comparison: @compare.compare_options(
      ignore_case=parsed.contains("ignore-case"),
      complete_records=style is Script(Ed) && !parsed.contains("brief"),
      ignore_all_space=parsed.contains("ignore-all-space"),
      ignore_space_change=parsed.contains("ignore-space-change"),
      ignore_trailing_space=parsed.contains("ignore-trailing-space"),
      strip_trailing_cr=parsed.contains("strip-trailing-cr"),
      ignore_blank_lines=parsed.contains("ignore-blank-lines"),
      ignore_lines?=ignored,
      ignore_tab_expansion=parsed.contains("ignore-tab-expansion"),
      expand_tabs=parsed.contains("expand-tabs"),
      initial_tab=parsed.contains("initial-tab"),
      suppress_blank_empty=parsed.contains("suppress-blank-empty"),
      tabsize=tabsize.unwrap_or(8L),
    ),
    brief: parsed.contains("brief"),
    report_identical: parsed.contains("report-identical-files"),
    text: parsed.contains("text"),
    style,
    horizon: if style is (Unified | Context) {
      horizon.max(context)
    } else {
      horizon
    },
    minimal: parsed.contains("minimal"),
    speed_large_files: parsed.contains("speed-large-files"),
    width: width.unwrap_or(130L),
    common: if parsed.contains("suppress-common-lines") {
      Omit
    } else if parsed.contains("left-column") {
      Left
    } else {
      Both
    },
    context,
    function_pattern,
    merge: if style is Merged {
      Some(@compare.MergeFormats::new(formats))
    } else {
      None
    },
    labels,
    output: if parsed.contains("paginate") {
      Paginated([])
    } else {
      Direct
    },
    colors: if use_color {
      Requested(parsed.last_value("palette").unwrap_or(""))
    } else {
      Off
    },
    recursive: parsed.contains("recursive"),
    follow_links: !parsed.contains("no-dereference"),
    exclusions,
    name_case,
    starting_file: starting_file.map(s => name_key(s, name_case)),
    new_file: parsed.contains("new-file"),
    unidirectional: parsed.contains("unidirectional-new-file"),
    command: command_prefix(args),
  }
  let pairs : Iter[(String, String)] = match
    (fixed.get("from-file"), fixed.get("to-file")) {
    (Some(_), Some(_)) =>
      raise DiffError("--from-file and --to-file both specified")
    (Some(left), None) => names.iter().map(right => (left, right))
    (None, Some(right)) => names.iter().map(left => (left, right))
    (None, None) =>
      match names[:] {
        [left, right] => [(left, right)].iter()
        [_, _, extra, ..] =>
          raise usage_error("extra operand " + @quoting.locale_word(extra))
        _ => {
          let last = names
            .last()
            .unwrap_or_else(() => args.last().unwrap_or("diff"))
          raise usage_error(
            "missing operand after " + @quoting.locale_word(last),
          )
        }
      }
  }
  let batch : OperandBatch = {
    left_dir: WorkingDirectory,
    right_dir: WorkingDirectory,
    stdin_closed: false,
  }
  let mut status = 0
  for (left, right) in pairs {
    let result = batch.compare(left, right, settings)
    status = status.max(result)
  }
  if settings.output is Paginated(messages) {
    for message in messages {
      @stdio.stdout.text.write(message)
    }
  }
  status
}

///|
fn padded(value : Int32, width : Int32) -> String {
  let text = value.to_string()
  "0".repeat(Int32::max(0, width - text.length())) + text
}

///|
fn context_date(date : @time.ZonedDateTime) -> String {
  let weekday = match date.weekday() {
    Monday => "Mon"
    Tuesday => "Tue"
    Wednesday => "Wed"
    Thursday => "Thu"
    Friday => "Fri"
    Saturday => "Sat"
    Sunday => "Sun"
  }
  let month = [
      "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov",
      "Dec",
    ][date.month() - 1]
  weekday +
  " " +
  month +
  " " +
  (if date.day() < 10 { " " } else { "" }) +
  date.day().to_string() +
  " " +
  padded(date.hour(), 2) +
  ":" +
  padded(date.minute(), 2) +
  ":" +
  padded(date.second(), 2) +
  " " +
  date.year().to_string()
}

///|
async fn header(
  input : InputPath,
  context : Bool,
  missing~ : Bool = false,
) -> String {
  let path = input.path
  if path == "-" {
    fail("unified stdin headers require an explicit --label")
  }
  let zone = @time_zone.load()
  let (seconds, nanos) = if missing {
    (0L, 0)
  } else {
    let time = @fs.mtime(path)
    (time.sec(), time.subsec_nanos())
  }
  let date = zone.at_unix(seconds, nanosecond=nanos)
  let name = @quoting.c_name(input.name)
  if context {
    return name + "\t" + context_date(date)
  }
  let offset = date.offset().seconds()
  let magnitude = if offset < 0 { -offset } else { offset }
  name +
  "\t" +
  padded(date.year(), 4) +
  "-" +
  padded(date.month(), 2) +
  "-" +
  padded(date.day(), 2) +
  " " +
  padded(date.hour(), 2) +
  ":" +
  padded(date.minute(), 2) +
  ":" +
  padded(date.second(), 2) +
  "." +
  padded(nanos, 9) +
  " " +
  (if offset < 0 { "-" } else { "+" }) +
  padded(magnitude / 3600, 2) +
  padded(magnitude % 3600 / 60, 2)
}

///|
pub async fn run_main() -> Unit {
  let status = run(@env.args()[1:]) catch {
    DiffError(message) => {
      @stdio.stderr.text.write("diff: \{message}\n")
      2
    }
    @args.CliError::CliError(message~, ..) => {
      @stdio.stderr.text.write("diff: \{message}\n")
      2
    }
    err => {
      @stdio.stderr.text.write("diff: \{diagnostic(err)}\n")
      2
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
