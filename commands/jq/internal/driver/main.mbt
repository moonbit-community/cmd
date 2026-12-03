///|
priv enum InputSource {
  Stdin
  File(String)
}

///|
priv enum QuerySource {
  Inline(String)
  File(String)
}

///|
priv struct CliOptions {
  query : QuerySource
  inputs : Array[InputSource]
  logs : Bool
  stream : Bool
  stream_errors : Bool
  raw_output : Bool
  ascii_output : Bool
  raw_zero : Bool
  compact_output : Bool
  null_input : Bool
  sort_keys : Bool
  join_output : Bool
  slurp : Bool
  raw_input : Bool
  exit_status : Bool
  color_output : Bool
  indent : Int32?
  tab : Bool
  arguments : Map[String, String]
  library_paths : Array[String]
}

///|
priv enum CliParseResult {
  Help
  Error(String)
  Run(CliOptions)
}

///|
priv suberror ArgError {
  ArgError(String)
}

///|
fn json_string_literal(value : String) -> String {
  Json::string(value).stringify()
}

///|
fn sort_json(value : Json) -> Json {
  match value {
    Object(fields) => {
      let entries = fields.to_array()
      entries.sort_by((left, right) => left.0.lexical_compare(right.0))
      let sorted : Map[String, Json] = Map([])
      for entry in entries {
        let key = entry.0
        sorted[key] = sort_json(entry.1)
      }
      Json::Json(sorted)
    }
    Array(items) => Json::Json(items.map(sort_json))
    other => other
  }
}

///|
fn prepare_args(args : ArrayView[String]) -> Array[String] raise ArgError {
  let prepared : Array[String] = []
  let mut index = 0
  let mut options = true
  let mut value_next = false
  while index < args.length() {
    let arg = args[index]
    if value_next || !options {
      prepared.push(arg)
      value_next = false
      index += 1
      continue
    }
    if arg == "--" {
      options = false
    }
    if arg == "--arg" || arg == "--argjson" {
      if index + 2 >= args.length() {
        raise ArgError("\{arg} requires NAME and VALUE")
      }
      prepared.push(arg + "=" + args[index + 1] + "\u{0}" + args[index + 2])
      index += 3
    } else {
      prepared.push(arg)
      index += 1
      if options {
        value_next = arg == "--indent" || arg == "-L" || arg == "--library-path"
      }
    }
  }
  prepared
}

///|
fn parse_cli(args : ArrayView[String]) -> CliParseResult {
  let normalized = prepare_args(args) catch {
    ArgError(message) =>
      return Error("jq: argument preparation failed: \{message}")
  }
  let parsed = @cli.parse(normalized, option_specs()) catch {
    @cli.CliError(option~, message~, ..) =>
      return Error("jq: \{message}: '\{option}'\n\{metadata_help()}")
  }
  if parsed.contains("help") {
    return Help
  }
  if parsed.contains("logs") && parsed.contains("null-input") {
    return Error(
      "jq: logs and null-input are mutually exclusive\n\{metadata_help()}",
    )
  }
  if parsed.contains("logs") && parsed.contains("raw-input") {
    return Error(
      "jq: logs and raw-input are mutually exclusive\n\{metadata_help()}",
    )
  }
  let mut indent = 2
  let mut tab = false
  let mut compact_output = false
  let indent_values = parsed.values("indent")
  let mut indent_index = 0
  for option in parsed.order {
    match option {
      "compact-output" => {
        compact_output = true
        tab = false
      }
      "tab" => {
        compact_output = false
        tab = true
      }
      "indent" => {
        let value = indent_values[indent_index]
        indent_index += 1
        let spaces = @string.parse_int(value) catch {
          _ => return Error("jq: indentation must be between -1 and 7")
        }
        if spaces < -1 || spaces > 7 || value.trim() != value {
          return Error("jq: indentation must be between -1 and 7")
        }
        // jq 1.8.2 uses tabs for -1 and keeps line breaks for zero spaces.
        compact_output = false
        indent = spaces.max(0)
        tab = spaces == -1
      }
      _ => ()
    }
  }
  let arguments : Map[String, String] = Map([])
  let string_args = parsed.values("arg")
  let json_args = parsed.values("argjson")
  let mut string_index = 0
  let mut json_index = 0
  for option in parsed.order {
    if option != "arg" && option != "argjson" {
      continue
    }
    let value = if option == "arg" {
      let value = string_args[string_index]
      string_index += 1
      value
    } else {
      let value = json_args[json_index]
      json_index += 1
      value
    }
    let parts : Array[String] = value
      .split("\u{0}")
      .map(item => item.to_owned())
      .collect()
    if parts.length() != 2 || parts[0] == "" {
      return Error("jq: --\{option} requires NAME and VALUE")
    }
    if option == "arg" {
      arguments[parts[0]] = json_string_literal(parts[1])
    } else {
      ignore(@json.parse(parts[1])) catch {
        _ =>
          return Error(
            "jq: invalid JSON text passed to --argjson\nUse jq --help for help with command-line options,\nor see the jq manpage, or online docs at https://jqlang.org",
          )
      }
      arguments[parts[0]] = parts[1]
    }
  }
  let positionals = parsed.operands
  let query = if parsed.contains("from-file") {
    guard positionals.get(0) is Some(path) else {
      return Error("jq: --from-file requires a filter file\n" + metadata_help())
    }
    QuerySource::File(path)
  } else {
    QuerySource::Inline(positionals.get(0).unwrap_or("."))
  }
  let inputs : Array[InputSource] = []
  for index in 1..<positionals.length() {
    let path = positionals[index]
    if path == "-" {
      inputs.push(Stdin)
    } else {
      inputs.push(File(path))
    }
  }
  if inputs.is_empty() {
    inputs.push(Stdin)
  }
  Run({
    query,
    inputs,
    logs: parsed.contains("logs"),
    stream: parsed.contains("stream") || parsed.contains("stream-errors"),
    stream_errors: parsed.contains("stream-errors"),
    raw_output: parsed.contains("raw-output") || parsed.contains("raw-output0"),
    ascii_output: parsed.contains("ascii-output"),
    raw_zero: parsed.contains("raw-output0"),
    compact_output,
    null_input: parsed.contains("null-input"),
    sort_keys: parsed.contains("sort-keys"),
    join_output: parsed.contains("join-output"),
    slurp: parsed.contains("slurp"),
    raw_input: parsed.contains("raw-input"),
    exit_status: parsed.contains("exit-status"),
    color_output: parsed.contains("color-output") &&
    !parsed.contains("monochrome-output"),
    indent: Some(indent),
    tab,
    arguments,
    library_paths: parsed.values("library-path"),
  })
}

///|
async fn read_query(source : QuerySource) -> String {
  match source {
    Inline(text) => text
    File(path) => @fs.read_file(path).text()
  }
}

///|
fn render_result(
  value : Json,
  raw_output : Bool,
  compact_output : Bool,
  sort_keys : Bool,
  indent : Int32?,
  tab : Bool,
  colors : Array[String]?,
) -> String {
  let value = if sort_keys { sort_json(value) } else { value }
  let spacing = match indent {
    Some(value) => value
    None => if compact_output { 0 } else { 2 }
  }
  if raw_output {
    match value {
      String(text) => text
      _ => render_json(value, !compact_output, spacing, tab, colors)
    }
  } else {
    render_json(value, !compact_output, spacing, tab, colors)
  }
}

///|
priv suberror RenderError {
  RenderError(String)
}

///|
async fn write_results(
  results : Iter[Json],
  raw_output : Bool,
  compact_output : Bool,
  join_output : Bool,
  sort_keys : Bool,
  indent : Int32?,
  tab : Bool,
  colors : Array[String]?,
  ascii~ : Bool = false,
  zero~ : Bool = false,
) -> Json? {
  let mut last : Json? = None
  for value in results {
    if zero && !ascii && value is String(text) && text.contains("\u0000") {
      raise RenderError(
        "Cannot dump a string containing NUL with --raw-output0 option",
      )
    }
    let rendered = render_result(
      value,
      raw_output && !ascii,
      compact_output,
      sort_keys,
      indent,
      tab,
      colors,
    )
    @stdio.stdout.write(if ascii { ascii_json(rendered) } else { rendered })
    if zero {
      @stdio.stdout.write("\u0000")
    } else if !join_output {
      @stdio.stdout.write("\n")
    }
    last = Some(value)
  }
  last
}

///|
fn status_for_results(values : Array[Json]) -> Int32 {
  match values.last() {
    None => 4
    Some(False | Null) => 1
    Some(_) => 0
  }
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args is ["--version" | "-V"] {
    @stdio.stdout.write("jq \{MODULE_VERSION}\n")
    return
  }
  let args = @env.args()[1:]
  match parse_cli(args) {
    Help => {
      @stdio.stdout.write(metadata_help())
      return
    }
    Error(msg) => {
      @stdio.stderr.write(msg)
      if !msg.has_suffix("\n") {
        @stdio.stderr.write("\n")
      }
      @env.exit(2)
      return
    }
    Run(options) => {
      let (palette, valid_colors) = parse_colors(@env.get_env_var("JQ_COLORS"))
      if !valid_colors {
        @stdio.stderr.write("Failed to set $JQ_COLORS\n")
      }
      let query_text = read_query(options.query) catch {
        err => {
          @stdio.stderr.write("moonjq: \{err}\n")
          @env.exit(2)
          return
        }
      }
      let (modules, linked) = try {
        let modules = Modules::new(options)
        modules.sources["<top-level>"] = query_text
        let program = @parser.parse_program(query_text)
        let directory = match options.query {
          Inline(_) => Some(@fs.realpath("."))
          File(path) =>
            Some(@path.Path(@fs.realpath(path)).dirname().to_string())
        }
        let linked = modules.link(program, directory, modules.main_scope())
        linked.scope.validate(linked.body) catch {
          @ast.Undefined(message, symbol, position, source) => {
            @stdio.stderr.write(
              compile_diagnostic(
                message,
                symbol,
                position,
                source,
                modules.sources.get(source).unwrap_or(query_text),
              ),
            )
            @env.exit(3)
            return
          }
        }
        (modules, linked)
      } catch {
        ModuleError(message) => {
          let prefix = if message.has_prefix("error loading data file") {
            "jq: "
          } else {
            "jq: error: "
          }
          @stdio.stderr.write(prefix + message + "\n\njq: 1 compile error\n")
          @env.exit(3)
          return
        }
        error => {
          @stdio.stderr.write("moonjq: \{error}\n")
          @env.exit(3)
          return
        }
      }
      let cursor = InputCursor::new(options, @stdio.stdin, message => {
        @stdio.stderr.write(message)
      })
      defer cursor.sources.close()
      try {
        let state : Evaluation = {
          query: linked.body,
          scope: linked.scope,
          cursor,
          modules,
          options,
          colors: if options.color_output {
            Some(palette)
          } else {
            None
          },
          last: None,
        }
        if options.null_input {
          state.emit(Json::null())
        } else {
          while cursor.next() is Some(value) {
            state.emit(value)
          }
        }
        if cursor.sources.status != 0 {
          @env.exit(cursor.sources.status)
          return
        }
        if options.exit_status {
          @env.exit(
            status_for_results(
              match state.last {
                None => []
                Some(value) => [value]
              },
            ),
          )
        }
      } catch {
        RenderError(message) => {
          let location = match cursor.sources.filename {
            Some(file) => "\{file}:\{cursor.sources.line}"
            None => "<unknown>"
          }
          @stdio.stderr.write("jq: error (at \{location}): \{message}\n")
          @env.exit(5)
          return
        }
        @ast.InputError(message) => {
          let filename = cursor.sources.filename.unwrap_or("<stdin>")
          @stdio.stderr.write(
            "jq: error (at \{filename}:\{cursor.sources.line}): " +
            message +
            "\n",
          )
          @env.exit(
            if cursor.sources.status != 0 {
              cursor.sources.status
            } else {
              5
            },
          )
          return
        }
        StreamError(message, line, column) => {
          @stdio.stderr.write(
            "jq: parse error: " +
            message +
            " at line " +
            line.to_string() +
            ", column " +
            column.to_string() +
            "\n",
          )
          @env.exit(
            if cursor.sources.status != 0 {
              cursor.sources.status
            } else if options.stream {
              5
            } else {
              4
            },
          )
          return
        }
        err => {
          @stdio.stderr.write("moonjq: \{err}\n")
          @env.exit(
            if cursor.sources.status != 0 {
              cursor.sources.status
            } else {
              match err {
                @json.ParseError::_ | @utf8.Malformed(_) => 4
                _ => 5
              }
            },
          )
          return
        }
      }
    }
  }
}
