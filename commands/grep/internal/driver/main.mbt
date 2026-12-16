///|
#derive(Eq)
priv enum BinaryMode {
  Report
  Text
  WithoutMatch
}

///|
priv struct GrepOptions {
  fixed : Bool
  extended : Bool
  only_matching : Bool
  ignore_case : Bool
  invert : Bool
  line_number : Bool
  byte_offset : Bool
  count : Bool
  files_with_matches : Bool
  files_without_match : Bool
  quiet : Bool
  force_filename : Bool
  no_filename : Bool
  whole_line : Bool
  word : Bool
  line_buffered : Bool
  tab_width : Int32
  suppress_messages : Bool
  zero_terminated : Bool
  null_filename : Bool
  stdin_label : String
  group_separator : String?
  max_count : UInt64?
  before_context : Int32
  after_context : Int32
  context_enabled : Bool
  binary_mode : BinaryMode
  colors : @render.Palette?
}

///|
priv enum Matcher {
  Unicode(@bytere.Utf8Pattern, Bool, Bool)
  Fixed(Array[Bytes], Bool, Bool)
  ManyFixed(@bytere.LiteralSet)
  Regular(Array[@bytere.RecordMatcher], Bool, Bool)
}

///|
priv suberror GrepError {
  GrepError(String)
}

///|
priv struct Record {
  data : BytesView
  terminated : Bool
  number : Int64
  offset : Int64
}

///|
fn split_lines(text : String) -> Array[String] {
  if text.is_empty() {
    return []
  }
  let lines : Array[String] = text.split("\n").map(v => v.to_owned()).collect()
  if text.has_suffix("\n") {
    ignore(lines.pop())
  }
  lines
}

///|
fn bytes_as_string(bytes : BytesView) -> String {
  let output = StringBuilder(capacity=bytes.length())
  for byte in bytes {
    output.write_char(byte.to_int().unsafe_to_char())
  }
  output.to_string()
}

///|
fn compile_matcher(
  patterns : Array[String],
  options : GrepOptions,
  profile~ : @textwidth.Profile = CBytes,
) -> Matcher raise {
  if profile == Utf8 {
    return Unicode(
      @bytere.compile_utf8(
        patterns,
        fixed=options.fixed,
        extended=options.extended,
        ignore_case=options.ignore_case,
      ),
      options.whole_line,
      options.word,
    )
  }
  if options.fixed {
    let literals = patterns.map(text => {
      let bytes = @utf8.encode(text)
      if options.ignore_case {
        folded_bytes(bytes[:])
      } else {
        bytes
      }
    })
    if !options.whole_line &&
      !options.word &&
      literals.length() >= 4 &&
      @bytere.LiteralSet::new(literals) is Some(set) {
      return ManyFixed(set)
    }
    return Fixed(literals, options.whole_line, options.word)
  }
  let compiled : Array[@bytere.RecordMatcher] = []
  for pattern in patterns {
    compiled.push(
      @bytere.compile(
        bytes_as_string(@utf8.encode(pattern)),
        extended=options.extended,
        grep_syntax=true,
        ignore_case=options.ignore_case,
      ).record_matcher(),
    )
  }
  Regular(compiled, options.whole_line, options.word)
}

///|
async fn read_text(path : String) -> String {
  let bytes = if path == "-" {
    @stdio.stdin.read_all()
  } else {
    @fs.read_binary(path)
  }
  @utf8.decode(bytes, ignore_bom=false)
}

///|
fn parse_context(value : String) -> Int32 raise GrepError {
  let count = @string.parse_int(value) catch {
    _ => raise GrepError("grep: invalid context length argument: '\{value}'")
  }
  if count < 0 {
    raise GrepError("grep: invalid context length argument: '\{value}'")
  }
  count
}

///|
async fn write_record(
  record : Record,
  matcher : Matcher,
  path : String,
  options : GrepOptions,
  prefix_filename : Bool,
  selected : Bool,
  output : &@io.BinaryWriter,
) -> Unit {
  if prefix_filename || options.line_number || options.byte_offset {
    let prefix = @buffer.Buffer()
    options.write_prefix(
      prefix,
      path,
      prefix_filename,
      record.number,
      record.offset,
      selected,
      !record.data.is_empty(),
    )
    output.write(prefix.to_bytes())
  }
  if options.colors is Some(palette) {
    return write_colored_record(
      palette, record, matcher, options, selected, output,
    )
  }
  if record.terminated {
    let start = record.data.start_offset()
    output.write(record.data.data()[start:start + record.data.length() + 1])
  } else {
    output.write(record.data)
    output.write(if options.zero_terminated { b"\x00" } else { b"\n" })
  }
}

///|
fn GrepOptions::offset_text(self : GrepOptions, value : Int64) -> String {
  let digits = value.to_string()
  if digits.length() >= self.tab_width {
    return digits
  }
  String::make(self.tab_width - digits.length(), ' ') + digits
}

///|
fn GrepOptions::align_to_size(self : GrepOptions, size : Int64) -> GrepOptions {
  let maximum = if self.line_number && size < @int64.MAX_VALUE {
    size + 1L
  } else {
    size
  }
  { ..self, tab_width: maximum.to_string().length(), }
}

///|
async fn stdin_context(position : Ref[Int64]) -> @fs.File? {
  match @async.platform {
    Linux => {
      for line in @fs.read_text("/proc/self/fdinfo/0").split("\n") {
        if line.strip_prefix("pos:") is Some(value) {
          position.val = @string.parse_int64(value.trim(), radix=10)
          return Some(@fs.open("/proc/self/fd/0", mode=ReadOnly))
        }
      }
      fail("missing standard input position")
    }
    // Darwin duplicates the descriptor. Track bytes consumed across '-' operands.
    MacOS => Some(@fs.open("/dev/fd/0", mode=ReadOnly))
    _ => None
  }
}

///|
async fn process_source(
  path : String,
  matcher : Matcher,
  options : GrepOptions,
  prefix_filename : Bool,
  previous_group : Ref[Bool],
  stdin_position : Ref[Int64],
) -> Bool {
  if path == "-" {
    let kind = if options.max_count is Some(_) {
      Some(@terminal.descriptor_kind(0)) catch {
        _ => None
      }
    } else {
      None
    }
    let preserve_offset = options.max_count is Some(_) &&
      kind is (Some(Regular) | None)
    let context = if kind is Some(Regular) && options.after_context > 0 {
      stdin_context(stdin_position)
    } else {
      None
    }
    defer (if context is Some(file) { file.close() })
    let options = if options.tab_width != 0 &&
      (@terminal.regular_stdin_size() catch { _ => None }) is Some(size) {
      options.align_to_size(size)
    } else {
      options
    }
    process_reader(
      @stdio.stdin,
      options.stdin_label,
      matcher,
      options,
      prefix_filename,
      preserve_offset~,
      context?=context.map(file => (file, stdin_position)),
      previous_group~,
    )
  } else {
    let file = @fs.open(path, mode=ReadOnly)
    defer file.close()
    let options = if options.tab_width != 0 && file.kind() is Regular {
      options.align_to_size(file.size())
    } else {
      options
    }
    process_reader(
      file,
      path,
      matcher,
      options,
      prefix_filename,
      previous_group~,
    )
  }
}

///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  if args.length() == 1 && (args[0] == "--version" || args[0] == "-V") {
    @stdio.stdout.text.write("grep \{MODULE_VERSION}\n")
    return
  }
  let specs = option_specs()
  let parsed = @cli.parse(context_args(args, specs), specs) catch {
    @cli.CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("grep: \{message}: '\{option}'\n")
      @env.exit(2)
      return
    }
  }
  let mut color = false
  let mut color_help = false
  for value in parsed.occurrences.get("color").unwrap_or([]) {
    match value.unwrap_or("auto").to_lower() {
      "always" | "yes" | "force" => color = true
      "never" | "no" | "none" => color = false
      "auto" | "tty" | "if-tty" =>
        color = @platform.terminal_output_enabled(IfTerminal, Stdout)
      _ => color_help = true
    }
  }
  if parsed.contains("help") || color_help {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let (before_context, after_context) = try {
    let mut before : Int32? = None
    let mut after : Int32? = None
    let mut both = DEFAULT_BEFORE_CONTEXT
    let positions : Map[String, Int32] = Map([])
    for name in parsed.order {
      if name == "context" ||
        name == "before-context" ||
        name == "after-context" {
        let index = positions.get(name).unwrap_or(0)
        let size = parse_context(parsed.occurrences[name][index].unwrap())
        positions[name] = index + 1
        match name {
          "before-context" => before = Some(size)
          "after-context" => after = Some(size)
          _ => both = size
        }
      }
    }
    let before = before.unwrap_or(both)
    let after = after.unwrap_or(
      if parsed.contains("context") {
        both
      } else {
        DEFAULT_AFTER_CONTEXT
      },
    )
    (before, after)
  } catch {
    GrepError(message) => {
      @stdio.stderr.text.write(message + "\n")
      @env.exit(2)
      return
    }
  }
  let binary_mode = match
    parsed.last_occurrence(["binary-files", "text", "without-match"]) {
    Some("text") => Text
    Some("without-match") => WithoutMatch
    _ =>
      match parsed.last_value("binary-files") {
        None | Some("binary") => Report
        Some("text") => Text
        Some("without-match") => WithoutMatch
        Some(value) => {
          @stdio.stderr.text.write(
            "grep: unknown binary-files type '\{value}'\n",
          )
          @env.exit(2)
          return
        }
      }
  }
  let max_count = match parsed.last_value("max-count") {
    Some(text) => {
      let trimmed = text.trim_start(chars=" \t")
      let digits = match trimmed {
        ['+' | '-', .. rest] => rest
        _ => trimmed
      }
      if digits.is_empty() || !digits.iter().all(c => c is ('0'..<='9')) {
        @stdio.stderr.text.write("grep: invalid max count\n")
        @env.exit(2)
        return
      }
      if trimmed.has_prefix("-") && digits.iter().any(c => c != '0') {
        None
      } else {
        try @string.parse_uint64(digits) catch {
          _ => None
        } noraise {
          n => Some(n)
        }
      }
    }
    None => None
  }
  let (colors, warning) = if color {
    let (palette, warning) = @render.Palette::parse(
      @env.get_env_var("GREP_COLORS").unwrap_or(""),
      @env.get_env_var("GREP_COLOR").unwrap_or(""),
    )
    (Some(palette), warning)
  } else {
    (None, None)
  }
  let quiet = parsed.contains("quiet")
  let listed = if quiet {
    None
  } else {
    parsed.last_occurrence(["files-with-matches", "files-without-match"])
  }
  let perl = parsed.contains("perl-regexp")
  if perl &&
    ["fixed-strings", "basic-regexp", "extended-regexp"].any(name => {
      parsed.contains(name)
    }) {
    @stdio.stderr.text.write("grep: conflicting matchers specified\n")
    @env.exit(2)
    return
  }
  let options : GrepOptions = {
    colors,
    fixed: parsed.last_occurrence([
      "fixed-strings", "extended-regexp", "basic-regexp",
    ]) ==
    Some("fixed-strings"),
    extended: perl ||
    parsed.last_occurrence(["fixed-strings", "extended-regexp", "basic-regexp"]) ==
    Some("extended-regexp"),
    only_matching: parsed.contains("only-matching"),
    ignore_case: parsed.last_occurrence(["ignore-case", "no-ignore-case"]) ==
    Some("ignore-case"),
    invert: parsed.contains("invert-match"),
    line_number: parsed.contains("line-number"),
    byte_offset: parsed.contains("byte-offset"),
    count: !quiet && listed is None && parsed.contains("count"),
    files_with_matches: listed == Some("files-with-matches"),
    files_without_match: listed == Some("files-without-match"),
    quiet,
    force_filename: parsed.last_occurrence(["with-filename", "no-filename"]) ==
    Some("with-filename"),
    no_filename: parsed.last_occurrence(["with-filename", "no-filename"]) ==
    Some("no-filename"),
    whole_line: parsed.contains("line-regexp"),
    word: parsed.contains("word-regexp"),
    line_buffered: parsed.contains("line-buffered"),
    tab_width: if parsed.contains("initial-tab") {
      19
    } else {
      0
    },
    suppress_messages: parsed.contains("no-messages"),
    zero_terminated: parsed.contains("null-data"),
    null_filename: parsed.contains("null"),
    stdin_label: parsed.last_value("label").unwrap_or("(standard input)"),
    group_separator: if parsed.last_occurrence([
        "group-separator", "no-group-separator",
      ]) ==
      Some("no-group-separator") {
      None
    } else {
      Some(parsed.last_value("group-separator").unwrap_or("--"))
    },
    max_count,
    before_context,
    after_context,
    context_enabled: parsed.contains("before-context") ||
    parsed.contains("after-context") ||
    parsed.contains("context"),
    binary_mode,
  }
  let arguments = parsed.values("regexp")
  let pattern_files = parsed.values("file")
  let files = parsed.operands
  if arguments.is_empty() && pattern_files.is_empty() {
    if files.is_empty() {
      @stdio.stderr.text.write("grep: missing pattern\n")
      @env.exit(2)
      return
    }
    arguments.push(files.remove(0))
  }
  let patterns = arguments
    .iter()
    .flat_map(value => value.split("\n"))
    .map(StringView::to_owned)
    .to_array()
  let selection = selection_from_args(parsed) catch {
    SelectionError(status, message) => {
      @stdio.stderr.text.write(message + "\n")
      @env.exit(status)
      return
    }
    error => {
      @stdio.stderr.text.write("grep: \{error}\n")
      @env.exit(2)
      return
    }
  }
  if max_count == Some(0UL) && !options.files_without_match {
    @env.exit(1)
    return
  }
  for pattern_file in pattern_files {
    let text = read_text(pattern_file) catch {
      err => {
        if !options.suppress_messages {
          @stdio.stderr.text.write(
            "grep: '\{pattern_file}': \{@stream.transport_cause(err)}\n",
          )
        }
        @env.exit(2)
        return
      }
    }
    patterns.append(split_lines(text))
  }
  if perl {
    if patterns.length() > 1 {
      @stdio.stderr.text.write(
        "grep: the -P option only supports a single pattern\n",
      )
      @env.exit(2)
      return
    }
    if patterns is [pattern] {
      patterns[0] = perl_pattern(pattern) catch {
        GrepError(message) => {
          @stdio.stderr.text.write("grep: \{message}\n")
          @env.exit(2)
          return
        }
      }
    }
  }
  let impossible = if patterns.is_empty() {
    !options.invert
  } else {
    options.invert &&
    !options.whole_line &&
    !options.word &&
    patterns.iter().all(s => s.is_empty())
  }
  if impossible && !options.files_without_match {
    @env.exit(1)
    return
  }
  if warning is Some(message) {
    @stdio.stderr.text.write(message)
  }
  let matcher = compile_matcher(patterns, options, profile=@textwidth.current()) catch {
    @bytere.PatternError("Invalid collation character") => {
      @stdio.stderr.text.write("grep: Invalid collation character\n")
      @env.exit(2)
      return
    }
    @bytere.PatternError(message) => {
      @stdio.stderr.text.write("grep: invalid regular expression: \{message}\n")
      @env.exit(2)
      return
    }
    err => {
      @stdio.stderr.text.write("grep: invalid regular expression: \{err}\n")
      @env.exit(2)
      return
    }
  }
  let implicit = files.is_empty() && selection.directories is Recurse
  if files.is_empty() {
    files.push(if implicit { "." } else { "-" })
  }
  let search : Search = {
    selection,
    options,
    matcher,
    multiple: files.length() > 1,
    previous_group: Ref(false),
    stdin_position: Ref(0L),
    matched: false,
    failed: false,
  }
  for operand in files {
    search.operand(operand, implicit~)
    if search.matched && options.quiet {
      return
    }
  }
  if search.failed {
    @env.exit(2)
  } else if !search.matched {
    @env.exit(1)
  }
}
