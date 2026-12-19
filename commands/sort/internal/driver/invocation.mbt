///|
fn normalized_args(
  args : ArrayView[String],
) -> Array[String] raise @args.CliError {
  let result : Array[String] = []
  let mut options = true
  let mut value_next = false
  for arg in args {
    if value_next {
      result.push(arg)
      value_next = false
      continue
    }
    if options && arg == "--" {
      options = false
    }
    if options && (arg == "--check-quiet" || arg.has_prefix("--check-quiet=")) {
      raise CliError(kind=UnknownOption, option=arg, message="unknown option")
    }
    result.push(
      if options && arg == "--check=quiet" {
        "--check-quiet"
      } else {
        arg
      },
    )
    if options {
      if [
          "--key", "--field-separator", "--output", "--random-source", "--sort",
          "--buffer-size", "--temporary-directory", "--batch-size", "--files0-from",
          "--parallel", "--compress-program",
        ].contains(arg) {
        value_next = true
      } else if arg.has_prefix("-") && !arg.has_prefix("--") {
        for offset in 1..<arg.length() {
          if arg[offset] is ('k' | 't' | 'o' | 'S' | 'T') {
            value_next = offset + 1 == arg.length()
            break
          }
        }
      }
    }
  }
  result
}

///|
fn parse_args(
  args : ArrayView[String],
) -> @args.ParsedArgs raise @args.CliError {
  @args.parse(normalized_args(args), option_specs())
}

///|
fn one_path(
  parsed : @args.ParsedArgs,
  name : String,
  label : String,
) -> String? raise CliError {
  let values = parsed.values(name)
  guard values.get(0) is Some(first) else { return None }
  if values.any(value => value != first) {
    raise @order.CliError("sort: multiple \{label} specified")
  }
  Some(first)
}

///|
async fn preflight_sources(sources : Array[String]) -> Unit {
  for source in sources {
    if source != "-" {
      let file = @fs.open(source, mode=ReadOnly) catch {
        @os_error.OsError(_, ..) as error =>
          raise @order.CliError(
            "sort: cannot read: \{source}: \{os_message(error)}",
          )
        error => raise error
      }
      file.close()
    }
  }
}

///|
async fn prepare_output(path : String, merge : Bool) -> Unit {
  let file = @fs.open(
    path,
    mode=WriteOnly,
    create_mode=if merge { CreateNew } else { OpenOrCreate },
  ) catch {
    @os_error.OsError(AlreadyExists, ..) if merge =>
      raise @order.CliError(
        "sort: unsupported capability: merge into existing output",
      )
    @os_error.OsError(_, ..) as error =>
      raise @order.CliError("sort: open failed: \{path}: \{os_message(error)}")
    error => raise error
  }
  file.close()
}

///|
async fn execute_sort(parsed : @args.ParsedArgs) -> Int32 {
  for value in parsed.values("parallel") {
    let (count, end) = resource_number(value, "--parallel")
    guard end == value.length() else {
      raise @order.CliError("sort: invalid --parallel argument '\{value}'")
    }
    guard count > 0 else {
      raise @order.CliError("sort: number in parallel must be nonzero")
    }
  }
  if parsed.contains("compress-program") {
    raise @order.CliError(
      "sort: external compression of temporary runs is unavailable",
    )
  }
  let (budget, fan_in) = resource_controls(parsed)
  let output_path = one_path(parsed, "output", "output files")
  let source = one_path(parsed, "random-source", "random sources")
  if parsed.contains("check") && parsed.contains("check-quiet") {
    raise @order.CliError("sort: options '-cC' are incompatible")
  }
  let global = default_modifiers(parsed)
  let separator = match parsed.last_value("field-separator") {
    Some(text) => {
      let bytes = @utf8.encode(text)
      if bytes.length() != 1 {
        raise @order.CliError("sort: the field separator must be a single byte")
      }
      Some(bytes[0])
    }
    None => None
  }
  let specs = parsed.values("key").map(key => @order.parse_key(key, global))
  if specs.is_empty() {
    @order.validate_ordering(global)
  } else {
    for spec in specs {
      @order.validate_ordering(spec.modifiers)
    }
  }
  let need_random = if specs.is_empty() {
    global.mode == Random
  } else {
    specs.any(spec => spec.modifiers.mode == Random)
  }
  let seed = if need_random { random_seed(source) } else { b"" }
  let check = parsed.contains("check") || parsed.contains("check-quiet")
  let check_letter = if parsed.contains("check-quiet") { "C" } else { "c" }
  let debug = parsed.contains("debug")
  if debug {
    if check || output_path is Some(_) {
      raise @order.CliError(
        "sort: options '--debug -\{if check {check_letter}else{"o"}}' are incompatible",
      )
    }
    @stdio.stderr.text.write(
      "sort: text ordering performed using simple byte comparison\n",
    )
    if (
        specs.is_empty() &&
        global.mode is (Numeric | GeneralNumeric | HumanNumeric)
      ) ||
      specs.any(s => {
        s.modifiers.mode is (Numeric | GeneralNumeric | HumanNumeric)
      }) {
      @stdio.stderr.text.write(
        "sort: numbers use '.' as a decimal point in this locale\n",
      )
    }
    for i, spec in specs {
      if separator is None &&
        !spec.start.skip_blanks &&
        spec.modifiers.mode is Lexical {
        @stdio.stderr.text.write(
          "sort: leading blanks are significant in key \{i+1}; consider also specifying 'b'\n",
        )
      }
    }
  }
  if check && output_path is Some(_) {
    raise @order.CliError("sort: options '-\{check_letter}o' are incompatible")
  }
  let sources = input_files(parsed)
  if check && sources.length() > 1 {
    raise @order.CliError(
      "sort: extra operand '\{sources[1]}' not allowed with -\{check_letter}",
    )
  }
  preflight_sources(sources)
  let delimiter = if parsed.contains("zero-terminated") {
    b'\x00'
  } else {
    b'\n'
  }
  let unique = parsed.contains("unique")
  let stable = parsed.contains("stable")
  if check {
    return check_source(
      sources[0],
      delimiter,
      specs,
      global,
      separator,
      seed,
      unique~,
      stable~,
      diagnose=parsed.contains("check"),
    )
  }
  if output_path is Some(path) {
    prepare_output(path, parsed.contains("merge"))
  }
  sort_sources(
    sources,
    @stdio.stdout,
    delimiter,
    specs,
    global,
    separator,
    unique~,
    stable~,
    merge=parsed.contains("merge"),
    debug~,
    seed~,
    output_path~,
    budget~,
    fan_in~,
    temporary_directories=parsed.values("temporary-directory"),
  )
}
