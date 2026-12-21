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
priv enum OutputFormat {
  Plain
  Patch(
    context_format~ : Bool,
    context~ : Int32,
    functions~ : @compare.LinePattern?,
  )
  Columns(width~ : Int64, common~ : @compare.CommonLines)
  Merge(@compare.MergeFormats)
  EditCommands(@compare.ScriptFormat)
}

///|
priv struct DiffSettings {
  comparison : @compare.CompareOptions
  brief : Bool
  report_identical : Bool
  text : Bool
  format : OutputFormat
  horizon : Int32
  minimal : Bool
  speed_large_files : Bool
  mut colors : ColorRequest
  output : OutputMode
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
  match self.format {
    Merge(formats) => formats.shows_common
    Columns(common~, ..) => common != Omit
    _ => false
  }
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
  let fixed : Map[String, String] = Map([])
  let exclusions = @fswalk.Exclusions::new()
  let profile = @textwidth.current()
  let mut name_case : @textwidth.Profile? = None
  let mut starting_file : String? = None
  let labels : Array[String] = []
  let mut use_color = false
  let ignored = LinePatterns::new(profile)
  let functions = LinePatterns::new(profile)
  let formats : Map[String, String] = Map([])
  let mut tabsize : Int64? = None
  let mut width : Int64? = None
  let mut horizon = 0
  let mut style : Style? = None
  for (mode, value) in parsed.ordered_options() {
    let next : Style = match mode {
      "color" => {
        let when = value.unwrap_or("auto")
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
        labels.push(value.unwrap())
        continue
      }
      name if merge_option(name[:]) => {
        set_format(formats, name, value.unwrap())
        Merged
      }
      "ignore-matching-lines" => {
        ignored.add(value.unwrap())
        continue
      }
      "show-function-line" => {
        functions.add(value.unwrap())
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
        let raw = value.unwrap()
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
        let raw = value.unwrap()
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
        let raw = value.unwrap()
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
          @utf8.encode(value.unwrap()),
          insensitive=name_case is Some(_),
        )
        continue
      }
      "exclude-from" => {
        let path = value.unwrap()
        exclusions.read_file(path, insensitive=name_case is Some(_)) catch {
          @fswalk.ExcludeFileError(reason) =>
            raise DiffError(path + ": " + reason)
        }
        continue
      }
      "starting-file" => {
        let value = value.unwrap()
        if starting_file is Some(old) && old != value {
          raise usage_error(
            "conflicting -S option value " + @quoting.locale_word(value),
          )
        }
        starting_file = Some(value)
        continue
      }
      "from-file" | "to-file" => {
        let value = value.unwrap()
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
    format: match style {
      Normal => Plain
      Unified | Context =>
        Patch(
          context_format=style is Context,
          context~,
          functions=function_pattern,
        )
      SideBySide =>
        Columns(
          width=width.unwrap_or(130L),
          common=if parsed.contains("suppress-common-lines") {
            Omit
          } else if parsed.contains("left-column") {
            Left
          } else {
            Both
          },
        )
      Merged => Merge(@compare.MergeFormats::new(formats))
      Script(mode) => EditCommands(mode)
    },
    horizon: if style is (Unified | Context) {
      horizon.max(context)
    } else {
      horizon
    },
    minimal: parsed.contains("minimal"),
    speed_large_files: parsed.contains("speed-large-files"),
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
pub async fn run_main() -> Unit {
  let status = run(@env.args()[1:]) catch {
    DiffError(message) => {
      @stdio.stderr.text.write("diff: \{message}\n")
      2
    }
    @args.CliError::CliError(kind=UnknownOption, ..) as error => {
      @stdio.stderr.text.write(@args.option_diagnostic("diff", error))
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
