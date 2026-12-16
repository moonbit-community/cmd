///|
const MAX_CONFIG_DEPTH = 5

///|
priv suberror OptionConflict {
  OptionConflict(String)
}

///|
priv suberror ConfigLineError {
  ConfigLineError(String, String)
}

///|
priv suberror ConfigOptionError {
  ConfigOptionError(String, String)
}

///|
const MAX_CONFIG_LINE_BYTES = 10485760

///|
fn config_arguments(text : String) -> Array[String] raise {
  let args : Array[String] = []
  for raw in text.split("\n") {
    if @utf8.encode(raw.to_owned()).length() >= MAX_CONFIG_LINE_BYTES {
      raise UsageError("config line exceeds 10485760 bytes")
    }
    let line = raw.trim_start(chars=" \t").to_owned()
    if line == "" || line.has_prefix("#") {
      continue
    }
    let offset = args.length()
    let dashed = line.has_prefix("-")
    let mut end = 0
    while end < line.length() {
      let character = line.code_unit_at(end)
      if character == ' ' ||
        character == '\t' ||
        (!dashed && (character == '=' || character == ':')) {
        break
      }
      end += 1
    }
    let name = line[:end].to_owned()
    args.push(if dashed { name } else { "--" + name })
    let mut start = end
    while start < line.length() {
      let character = line.code_unit_at(start)
      if character == ' ' ||
        character == '\t' ||
        (!dashed && (character == '=' || character == ':')) {
        start += 1
      } else {
        break
      }
    }
    if start < line.length() && line.code_unit_at(start) == '"' {
      let value = StringBuilder()
      let mut escaped = false
      for character in line[start + 1:] {
        if escaped {
          value.write_char(
            match character {
              'n' => '\n'
              'r' => '\r'
              't' => '\t'
              'v' => '\u000b'
              other => other
            },
          )
          escaped = false
        } else if character == '\\' {
          escaped = true
        } else if character == '"' {
          break
        } else {
          value.write_char(character)
        }
      }
      args.push(value.to_string())
    } else {
      let mut end = start
      while end < line.length() &&
            ![' ', '\t', '\r', '\n', '\u000b', '\u000c'].contains(
              line.code_unit_at(end).to_int().to_char().unwrap(),
            ) {
        end += 1
      }
      if end > start {
        args.push(line[start:end].to_owned())
      }
    }
    let specs = option_specs()
    let flag = specs.any(spec => {
      !spec.takes_value &&
      (
        args[offset] == "--" + spec.name ||
        spec.short.map(short => "-" + short.to_string()) == Some(args[offset])
      )
    })
    if flag && args.length() == offset + 2 && args[offset + 1] == "" {
      ignore(args.pop())
    }
    let parsed = @cli.parse(args[offset:], specs) catch {
      @cli.CliError(kind~, ..) =>
        raise ConfigLineError(
          name,
          match kind {
            UnknownOption => "is unknown"
            MissingOptionValue => "requires parameter"
            _ => "is badly used here"
          },
        )
    }
    if !parsed.operands.is_empty() {
      raise ConfigLineError(name, "had unsupported trailing garbage")
    }
    if !parsed.contains("max-filesize") &&
      parsed.order.any(name => {
        specs.any(spec => spec.name == name && spec.takes_value)
      }) &&
      !parsed
      .last_value("header")
      .map(value => value.has_prefix("@"))
      .unwrap_or(false) {
      ignore(parse_options(args[offset:])) catch {
        _ =>
          raise ConfigLineError(
            name,
            if parsed.order.any(name => {
                [
                  "retry", "retry-delay", "retry-max-time", "max-redirs", "connect-timeout",
                  "max-time", "idle-timeout",
                ].contains(name)
              }) {
              "expected a proper numerical parameter"
            } else {
              "is badly used here"
            },
          )
      }
    }
  }
  args
}

///|
async fn config_text(path : String) -> String {
  if path == "-" {
    @stdio.stdin.read_all().text()
  } else {
    @fs.read_file(path).text()
  }
}

///|
async fn config_file_into(
  output : Array[String],
  text : String,
  path : String,
  read : async (String) -> String,
  depth : Int32,
  file_headers~ : Set[Int32],
  variables~ : Map[String, Bytes],
  data~ : RequestData,
  options~ : Options = default_options(),
) -> Unit {
  let mut number = 0
  for line in text.split("\n") {
    let args = config_arguments(line.to_owned()) catch {
      ConfigLineError(option, reason) => {
        let parsed = try @cli.parse(output, option_specs()) catch {
          _ => None
        } noraise {
          parsed => Some(parsed)
        }
        let silent = parsed
          .map(parsed => enabled(parsed, "silent"))
          .unwrap_or(false)
        if !silent ||
          parsed.map(parsed => enabled(parsed, "show-error")).unwrap_or(false) {
          config_diagnostic(
            (if path == "-" { "<stdin>" } else { path }) +
            ":" +
            (number + 1).to_string() +
            " config file option '" +
            option +
            "' " +
            reason,
          )
        }
        raise ConfigOptionError(
          "--config",
          if reason == "is unknown" {
            "found an unknown config option"
          } else {
            reason
          },
        )
      }
      error => raise error
    }
    if args.is_empty() {
      continue
    }
    number += 1
    expand_config_into(
      output,
      args,
      read,
      depth,
      file_headers~,
      variables~,
      data~,
      options~,
    ) catch {
      ConfigOptionError(option, reason) as error => {
        config_report(
          output,
          (if path == "-" { "<stdin>" } else { path }) +
          ":" +
          number.to_string() +
          " config file option '" +
          option.trim_start(chars="-").to_owned() +
          "' " +
          reason,
        )
        if reason == "error encountered when reading a file" {
          config_report(output, "cannot read config from '" + path + "'")
        }
        raise error
      }
      error => raise error
    }
  }
}

///|
async fn config_report(output : Array[String], message : String) -> Unit {
  let parsed = try @cli.parse(output, option_specs()) catch {
    _ => None
  } noraise {
    parsed => Some(parsed)
  }
  if !parsed.map(parsed => enabled(parsed, "silent")).unwrap_or(false) ||
    parsed.map(parsed => enabled(parsed, "show-error")).unwrap_or(false) {
    config_diagnostic(message)
  }
}

///|
async fn config_diagnostic(
  message : String,
  prefix~ : Bytes = b"curl: ",
) -> Unit {
  // Curl's non-terminal diagnostic width is 79 bytes including its prefix.
  let bytes = @utf8.encode(message)
  let width = 79 - prefix.length()
  let mut offset = 0
  while offset < bytes.length() {
    let mut count = (bytes.length() - offset).min(width)
    if bytes.length() - offset > width {
      let mut cut = width - 1
      while cut > 0 &&
            bytes[offset + cut] != b' ' &&
            bytes[offset + cut] != b'\t' {
        cut -= 1
      }
      if cut > 0 {
        count = cut + 1
      }
    }
    @stdio.stderr.write(
      prefix + bytes[offset:offset + count].to_owned() + b"\n",
    )
    offset += count
  }
}

///|
async fn warn_method_conflict(requested : String, earlier : String) -> Unit {
  config_diagnostic(
    "You can only select one HTTP request method! You asked for both " +
    requested +
    " and " +
    earlier +
    ".",
    prefix=b"Warning: ",
  )
}

///|
async fn reject_etag_urls(output : Array[String], argument : String) -> Unit {
  config_report(output, "The etag options only work on a single URL")
  raise ConfigOptionError(argument, "is badly used here")
}

///|
async fn config_url(
  output : Array[String],
  options : Options,
  argument : String,
  value : String,
) -> Unit {
  if value.is_empty() {
    raise ConfigOptionError(
      argument, "blank argument where content is expected",
    )
  }
  let source = value.strip_prefix("@")
  async fn add(url : String) -> Unit {
    if (options.etag_compare is Some(_) || options.etag_save is Some(_)) &&
      options.url_count > 0 {
      reject_etag_urls(output, argument)
    }
    if source is Some(_) {
      options.urls_from_file.insert(options.url_count)
    }
    options.url_count += 1
    output.append(["--url", url])
  }
  if source is Some(source) {
    try {
      if source == "-" {
        read_url_list(@stdio.stdin, add)
      } else {
        let file = @fs.open(
          @platform.normalize_input_separators(source.to_owned()),
          mode=ReadOnly,
        )
        defer file.close()
        read_url_list(file, add)
      }
    } catch {
      @os_error.OSError(_)
      | ConfigOptionError(_, _)
      | BadUrlList
      | @utf8.Malformed::_ =>
        raise ConfigOptionError(
          argument, "error encountered when reading a file",
        )
      error => raise error
    }
  } else {
    add(value)
  }
}

///|
async fn expand_config_into(
  output : Array[String],
  args : ArrayView[String],
  read : async (String) -> String,
  depth : Int32,
  file_headers~ : Set[Int32] = Set([]),
  variables~ : Map[String, Bytes] = Map([]),
  data~ : RequestData = RequestData::new(),
  options~ : Options = default_options(),
) -> Unit {
  let specs = option_specs()
  let mut index = 0
  while index < args.length() {
    let arg = args[index]
    index += 1
    if arg == "--" {
      for value in args[index:] {
        config_url(output, options, value, value)
      }
      break
    }
    let tokens : Array[(String, String?)] = []
    if arg.has_prefix("--") {
      match arg.split_once("=") {
        Some((name, value)) =>
          tokens.push((name.to_owned(), Some(value.to_owned())))
        None => tokens.push((arg, None))
      }
    } else if arg.has_prefix("-") && arg != "-" {
      let chars = arg.iter().to_array()
      for position = 1; position < chars.length(); position = position + 1 {
        let short = chars[position]
        let name = "-" + short.to_string()
        if specs.any(spec => spec.short == Some(short) && spec.takes_value) {
          tokens.push(
            (
              name,
              if position + 1 < chars.length() {
                Some(String::from_iter(chars[position + 1:].iter()))
              } else {
                None
              },
            ),
          )
          break
        }
        tokens.push((name, None))
      }
    } else {
      config_url(output, options, arg, arg)
      continue
    }
    for (spelling, attached) in tokens {
      let expand = spelling.has_prefix("--expand-")
      let name = if expand { "--" + spelling[9:].to_owned() } else { spelling }
      if expand && name.has_prefix("--no-") {
        raise ConfigOptionError(arg, "is unknown")
      }
      let spec = specs
        .iter()
        .find_first(spec => {
          name == "--" + spec.name ||
          spec.short.map(char => "-" + char.to_string()) == Some(name)
        })
      guard spec is Some(spec) else {
        if name.strip_prefix("--no-") is Some(positive) &&
          specs.any(option => {
            option.name[:] == positive &&
            (option.takes_value || option.name is ("http1.0" | "http1.1"))
          }) {
          raise ConfigOptionError(
            arg, "the given option cannot be reversed with a --no- prefix",
          )
        }
        raise ConfigOptionError(arg, "is unknown")
      }
      if spec.name == "next" {
        if options.url_count == 0 {
          config_report(output, "missing URL before --next")
          raise OptionConflict(name)
        }
        let previous = default_options()
        previous.url_count = options.url_count
        previous.max_file_size = options.max_file_size
        for i in options.urls_from_file {
          previous.urls_from_file.insert(i)
        }
        data.groups.push(
          parse_options(output, file_headers~, data~, options=previous),
        )
        options.urls_from_file.clear()
        options.url_count = 0
        options.max_file_size = 0L
        options.etag_save = None
        options.etag_compare = None
        file_headers.clear()
        data.post = None
        data.query = None
        data.range = None
        output.clear()
        if previous.parallel {
          output.push("--parallel")
        }
        output.append([
          "--parallel-max",
          previous.concurrency.to_string(),
          "--parallel-max-host",
          previous.per_host.to_string(),
        ])
        if previous.silent {
          output.push("--silent")
        }
        if previous.show_error {
          output.push("--show-error")
        }
        if previous.verbose {
          output.push("--verbose")
        }
        if previous.fail_early {
          output.push("--fail-early")
        }
        if !previous.progress_meter {
          output.push("--no-progress-meter")
        }
        if previous.compact_progress {
          output.push("--progress-bar")
        }
        continue
      }
      if spec.name == "help" {
        if attached is None &&
          index < args.length() &&
          !args[index].has_prefix("-") {
          index += 1
        }
        output.push("--help")
        continue
      }
      let takes_value = spec.takes_value
      if expand &&
        !takes_value &&
        (attached is Some(_) || index < args.length()) {
        raise ConfigOptionError(arg, "variable expansion failure")
      }
      let value = if !takes_value {
        None
      } else if attached is None {
        guard args.get(index) is Some(value) else {
          raise ConfigOptionError(arg, "requires parameter")
        }
        index += 1
        Some(value)
      } else {
        attached
      }
      let value = if value is Some(raw) &&
        (
          expand ||
          spec.name == "variable" ||
          is_post_option(spec.name) ||
          spec.name == "url-query"
        ) {
        async fn warn(message : String) -> Unit {
          if !enabled(@cli.parse(output, specs), "silent") {
            config_diagnostic(message, prefix=b"Warning: ")
          }
        }
        try {
          let bytes = if expand {
            expand_variables(raw, variables, warn)
          } else {
            @utf8.encode(raw)
          }
          if spec.name == "variable" {
            define_variable(bytes, variables, warn)
            continue
          }
          if is_post_option(spec.name) || spec.name == "url-query" {
            data.append(spec.name, bytes)
            // The final argument parser uses these options for method selection.
            // RequestData owns their expanded bytes, which need not be UTF-8.
            output.append([name, raw])
            continue
          }
          Some(variable_text(bytes))
        } catch {
          DataReadError(path) => {
            config_report(output, "Failed to open " + path)
            raise ConfigOptionError(
              spelling, "error encountered when reading a file",
            )
          }
          VariableRead(detail) => {
            if detail is Some(message) {
              config_report(output, message)
            }
            raise ConfigOptionError(
              spelling, "error encountered when reading a file",
            )
          }
          VariableSyntax =>
            raise ConfigOptionError(
              spelling, "syntax error in --variable argument",
            )
          VariableTooLarge => raise ConfigOptionError(spelling, "out of memory")
          VariableError(message) => {
            config_report(output, message)
            raise ConfigOptionError(spelling, "variable expansion failure")
          }
          err => raise err
        }
      } else {
        value
      }
      let current = if value is Some(value) { [name, value] } else { [name] }
      if spec.name == "url" && value is Some(url) {
        config_url(output, options, arg, url)
        continue
      }
      if spec.name is ("etag-save" | "etag-compare") && value is Some(path) {
        if options.url_count > 1 {
          reject_etag_urls(output, arg)
        }
        if path.is_empty() {
          raise ConfigOptionError(
            arg, "blank argument where content is expected",
          )
        }
        if spec.name == "etag-save" {
          options.etag_save = Some(path)
        } else {
          options.etag_compare = Some(path)
        }
        output.append(current)
        continue
      }
      ignore(@cli.parse(current, specs)) catch {
        @cli.CliError(message~, option~, ..) =>
          raise UsageError("\{message}: '\{option}'")
      }
      if spec.name is ("output" | "output-dir" | "dump-header") &&
        value == Some("") {
        raise ConfigOptionError(
          spelling, "blank argument where content is expected",
        )
      }
      if spec.name == "max-filesize" && value is Some(raw) {
        match parse_file_size(raw) {
          Ok(size) => options.max_file_size = size
          Err(reason) => raise ConfigOptionError(spelling, reason)
        }
        continue
      }
      if spec.name == "range" && value is Some(value) {
        if value.is_empty() {
          raise ConfigOptionError(
            spelling, "blank argument where content is expected",
          )
        }
        let (range, warning) = @download.ByteRange::parse(value)
        data.range = Some(range)
        if warning is Some(text) &&
          !enabled(@cli.parse(output, specs), "silent") {
          config_diagnostic(text, prefix=b"Warning: ")
        }
      }
      if spec.name is ("http1.0" | "http1.1") {
        let previous = @cli.parse(output, specs)
        if previous.last_occurrence(["http1.0", "http1.1"]) is Some(version) &&
          version != spec.name &&
          !enabled(previous, "silent") {
          @stdio.stderr.write(
            "Warning: Overrides previous HTTP version option\n",
          )
        }
      }
      if spec.name is ("fail" | "fail-with-body") {
        let previous = @cli.parse(output, specs)
        if !enabled(previous, "silent") {
          match (spec.name, http_failure(previous)) {
            ("fail", KeepBody) =>
              @stdio.stderr.write(
                "Warning: --fail deselects --fail-with-body here\n",
              )
            ("fail-with-body", DropBody) =>
              @stdio.stderr.write(
                "Warning: --fail-with-body deselects --fail here\n",
              )
            _ => ()
          }
        }
      }
      if spec.name == "head" || spec.name == "no-head" {
        let previous = @cli.parse(output, specs)
        let opposite = if spec.name == "head" { "no-head" } else { "head" }
        if previous.contains(opposite) {
          if !enabled(previous, "silent") {
            let (requested, earlier) = if spec.name == "head" {
              (HEAD_OPTION, GET_OPTION)
            } else {
              (GET_OPTION, HEAD_OPTION)
            }
            warn_method_conflict(requested, earlier)
          }
          raise OptionConflict("--" + spec.name)
        }
      }
      // Validate each value before a later option can read a file or stdin.
      // Cross-option constraints still belong to the final option assembly.
      if takes_value &&
        spec.name != "config" &&
        !(spec.name == "header" && value.unwrap().has_prefix("@")) {
        ignore(parse_options(current)) catch {
          InvalidProtocol(protocol) => {
            if protocol is Some(protocol) {
              config_report(output, "unrecognized protocol '" + protocol + "'")
            }
            raise OptionConflict(name)
          }
          error => raise error
        }
      }
      if (name == "--header" || name == "-H") &&
        value is Some(value) &&
        value.has_prefix("@") {
        let path = value[1:].to_owned()
        let text = read(path) catch {
          _ => {
            config_report(output, "Failed to open " + path)
            raise ConfigOptionError(
              name, "error encountered when reading a file",
            )
          }
        }
        for raw in text.split("\n") {
          let line = raw.trim_start(chars=" \t").to_owned()
          if line == "" || line.has_prefix("#") {
            continue
          }
          if @utf8.encode(raw.to_owned()).length() >= 102400 {
            raise ConfigOptionError(
              name, "error encountered when reading a file",
            )
          }
          let parsed = @cli.parse(output, option_specs())
          file_headers.insert(parsed.values("header").length())
          output.append(["--header", line])
        }
      } else if name == "--config" || name == "-K" {
        guard depth < MAX_CONFIG_DEPTH else {
          config_report(
            output,
            "Max config file recursion level reached (" +
            MAX_CONFIG_DEPTH.to_string() +
            ")",
          )
          raise ConfigOptionError(name, "is badly used here")
        }
        let path = value.unwrap()
        let text = read(path) catch {
          _ => {
            config_report(output, "cannot read config from '" + path + "'")
            raise ConfigOptionError(
              name, "error encountered when reading a file",
            )
          }
        }
        config_file_into(
          output,
          text,
          path,
          read,
          depth + 1,
          file_headers~,
          variables~,
          data~,
          options~,
        ) catch {
          ConfigOptionError(_, reason) => raise ConfigOptionError(name, reason)
          error => raise error
        }
      } else {
        output.push(name)
        if value is Some(value) {
          output.push(value)
        }
      }
    }
  }
}

///|
async fn configured_arguments(
  args : ArrayView[String],
  file_headers~ : Set[Int32],
  data~ : RequestData,
  options~ : Options = default_options(),
) -> Array[String] {
  let output : Array[String] = []
  let variables : Map[String, Bytes] = Map([])
  let disabled = args.get(0) == Some("--disable") ||
    args.get(0).map(arg => arg.has_prefix("-q")).unwrap_or(false)
  if !disabled {
    let candidates : Array[String] = []
    let locations = [
      ("CURL_HOME", "/.curlrc"),
      ("XDG_CONFIG_HOME", "/curlrc"),
      ("HOME", "/.curlrc"),
    ]
    if @env.get_env_var("XDG_CONFIG_HOME").unwrap_or("") == "" {
      locations.append([
        ("CURL_HOME", "/.config/curlrc"),
        ("HOME", "/.config/curlrc"),
      ])
    }
    for (variable, suffix) in locations {
      if @env.get_env_var(variable) is Some(directory) && directory != "" {
        candidates.push(directory + suffix)
      }
    }
    for path in candidates {
      let text = config_text(path) catch { _ => continue }
      config_file_into(
        output,
        text,
        path,
        config_text,
        0,
        file_headers~,
        variables~,
        data~,
        options~,
      ) catch {
        ConfigOptionError(_, _) => ()
        error => raise error
      }
      break
    }
  }
  expand_config_into(
    output,
    args,
    config_text,
    0,
    file_headers~,
    variables~,
    data~,
    options~,
  )
  output
}
