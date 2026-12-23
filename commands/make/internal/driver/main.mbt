///|
priv suberror MakeError {
  MakeError(String)
}

///|
priv struct Rule {
  target : String
  dependencies : Array[String]
  groups : Array[Prerequisites]
  recipes : Array[Recipe]
  mut phony : Bool
  mut stem : String?
}

///|
priv struct Database {
  original : Map[String, String]
  warn_undefined : Bool
  cwd : String
  variables : Map[String, Variable]
  private_names : Set[String]
  environment_overrides : Bool
  exported : ExportPolicy
  rules : Map[String, Rule]
  mut default_target : String?
  mut secondary_expansion : Bool
  mut invocation_level : Int32
  mut serial_children : Bool
}

///|
priv struct Settings {
  trace : Bool
  touch : Bool
  symlink_times : Bool
  jobs : Int32
  jobserver : Jobserver?
  expansion_lock : @async.Mutex
  cwd : String
  silent : Bool
  dry_run : Bool
  always_make : Bool
  keep_going : Bool
  new_files : Set[String]
  old_files : Set[String]
  question : Bool
  ignore_errors : Bool
  output : MakeOutput
}

///|
fn instantiate_pattern(rule : Rule, target : String) -> Rule? {
  guard rule.target.contains("%") else { return None }
  guard @syntax.pattern_match(rule.target, target) is Some(stem) else {
    return None
  }
  Some({
    target,
    dependencies: rule.dependencies.map(dep => replace_stem(dep, stem)),
    groups: rule.groups.map(group => {
      ..group,
      text: replace_stems(group.text, stem),
    }),
    recipes: rule.recipes.copy(),
    phony: rule.phony,
    stem: Some(stem),
  })
}

///|
fn path_in(cwd : String, path : String) -> String {
  if path == "" || @path.Path(path).is_absolute() {
    path
  } else {
    // Path.join would erase missing components and symlink-parent traversal.
    cwd + "/" + path
  }
}

///|
async fn newer(left : String, right : String, symlink_times : Bool) -> Bool {
  async fn timestamp(path : String) -> @fs.Timestamp {
    let stamp = @fs.mtime(path)
    if symlink_times {
      let link = @fs.mtime(path, follow_symlink=false)
      if link > stamp {
        return link
      }
    }
    stamp
  }
  timestamp(left) > timestamp(right)
}

///|
async fn command_environment(
  database : Database,
  automatic~ : Map[String, String] = Map([]),
) -> Map[String, String] {
  exported_environment(
    database.variables,
    automatic,
    0,
    database.cwd,
    database.exported,
    database.expansion(),
  )
}

///|
async fn run(arguments : Array[String]) -> Int32 {
  let requested_files : Array[String] = []
  let mut cwd = @env.current_dir().unwrap_or(".")
  let directories : Array[String] = []
  let search_path : Array[String] = []
  let evaluations : Array[String] = []
  let mut environment_overrides = false
  let mut ignore_errors = false
  let mut question = false
  let mut trace = false
  let mut touch = false
  let mut symlink_times = false
  let mut warn_undefined = false
  let mut print_database = false
  let mut synchronize = false
  let mut limit_load = false
  let mut print_directory = None
  let mut silent = false
  let mut dry_run = false
  let mut always_make = false
  let mut keep_going = false
  let mut jobs = DEFAULT_J
  let mut explicit_jobs = false
  let original_environment = @process.default_environment()
  let environment_variables : Map[String, Variable] = Map([])
  for name, value in original_environment {
    environment_variables[name] = {
      value,
      immediate: name != "MAKEFLAGS",
      origin: Environment,
    }
  }
  let decoded_flags = lookup_variable(
    "MAKEFLAGS",
    environment_variables,
    {},
    0,
    cwd~,
    exported=ExportPolicy::new(environment_variables.keys().collect()),
    state=Expansion::new(original=original_environment),
  )
  let inherited = parse_makeflags(decoded_flags)
  let inherited_arguments = command_arguments(inherited.options)
  let arguments = inherited_arguments + command_arguments(arguments)
  let new_files : Set[String] = Set([])
  let old_files : Set[String] = Set([])
  let mut options = true
  let targets : Array[String] = []
  let cli_assignments = inherited.assignments
  let mut index = 0
  while index < arguments.length() {
    let argument = arguments[index]
    if options && argument == "--" {
      options = false
    } else if options && value_option(argument) is Some(option) {
      index += 1
      guard arguments.get(index) is Some(value) && !value.is_empty() else {
        let reason = if index < arguments.length() {
          "the '-\{option}' option requires a non-empty string argument"
        } else if argument.has_prefix("--") {
          "option '\{argument}' requires an argument"
        } else {
          "option requires an argument -- '\{option}'"
        }
        raise MakeError(reason + "\n" + metadata_help().trim_end().to_owned())
      }
      let value = if option == 'E' { value } else { file_name(value) }
      match option {
        'W' => new_files.insert(value)
        'o' => old_files.insert(value)
        'f' => requested_files.push(value)
        _ => {
          let values = match option {
            'C' => directories
            'I' => search_path
            _ => evaluations
          }
          // Only -f repeats the same operand more than once.
          if !values.contains(value) {
            values.push(value)
          }
        }
      }
    } else if options &&
      metadata_option_matches("environment-overrides", argument) {
      environment_overrides = true
    } else if options && metadata_option_matches("ignore-errors", argument) {
      ignore_errors = true
    } else if options && metadata_option_matches("touch", argument) {
      touch = true
    } else if options &&
      metadata_option_matches("check-symlink-times", argument) {
      symlink_times = true
    } else if options && metadata_option_matches("print-data-base", argument) {
      print_database = true
    } else if options &&
      metadata_option_matches("warn-undefined-variables", argument) {
      warn_undefined = true
    } else if options &&
      (
        metadata_option_matches("trace", argument) ||
        metadata_option_matches("debug", argument) ||
        argument.has_prefix("--debug=")
      ) {
      trace = argument != "--debug=none"
    } else if options &&
      (
        metadata_option_matches("no-builtin-rules", argument) ||
        metadata_option_matches("no-builtin-variables", argument)
      ) {
      // No implicit rule database is installed.
      ()
    } else if options &&
      (
        argument.has_prefix("-O") ||
        argument == "--output-sync" ||
        argument.has_prefix("--output-sync=")
      ) {
      let mode = if argument.has_prefix("--") {
        argument.split("=").nth(1).unwrap_or("target")
      } else {
        argument[2:]
      }
      guard mode is ("" | "none" | "line" | "target" | "recurse") else {
        raise MakeError("invalid output-sync mode")
      }
      synchronize = mode != "none"
    } else if options &&
      (
        argument.has_prefix("-l") ||
        metadata_option_matches("load-average", argument) ||
        argument.has_prefix("--load-average=") ||
        argument.has_prefix("--max-load=")
      ) {
      let mut limit = if argument.has_prefix("--") {
        argument.split("=").nth(1).unwrap_or("")
      } else {
        argument[2:]
      }
      if limit.is_empty() &&
        arguments.get(index + 1) is Some(next) &&
        !next.is_empty() &&
        next[0] is ('0'..<='9' | '.') {
        index += 1
        limit = next[:]
      }
      limit_load = !limit.is_empty()
      if limit_load {
        ignore(
          @string.parse_double(limit) catch {
            _ => raise MakeError("invalid load average")
          },
        )
      }
    } else if options &&
      argument is ("--shuffle=none" | "--jobserver-style=fifo") {
      ()
    } else if options && metadata_option_matches("question", argument) {
      question = true
    } else if options && metadata_option_matches("print-directory", argument) {
      print_directory = Some(true)
    } else if options && metadata_option_matches("no-print-directory", argument) {
      print_directory = Some(false)
    } else if options && metadata_option_matches("silent", argument) {
      silent = true
    } else if options && metadata_option_matches("just-print", argument) {
      dry_run = true
    } else if options && metadata_option_matches("no-silent", argument) {
      silent = false
    } else if options && metadata_option_matches("stop", argument) {
      keep_going = false
    } else if options && metadata_option_matches("compatibility", argument) {
      ()
    } else if options && metadata_option_matches("always-make", argument) {
      always_make = true
    } else if options && metadata_option_matches("k", argument) {
      keep_going = true
    } else if options && metadata_option_matches("j", argument) {
      explicit_jobs = index >= inherited_arguments.length()
      jobs = 0
      if arguments.get(index + 1) is Some(value) && job_count(value) is Some(n) {
        index += 1
        jobs = n
      }
    } else if options &&
      (
        argument.has_prefix("--jobs=") ||
        (argument.has_prefix("-j") && argument.length() > 2)
      ) {
      explicit_jobs = index >= inherited_arguments.length()
      guard job_count(argument[if argument.has_prefix("--") { 7 } else { 2 }:])
        is Some(n) else {
        raise MakeError("the '-j' option requires a positive integer")
      }
      jobs = n
    } else if options && metadata_option_matches("version", argument) {
      @stdio.stdout.text.write("make \{MODULE_VERSION}\n")
      return 0
    } else if options && metadata_option_matches("help", argument) {
      @stdio.stdout.text.write(metadata_help())
      return 0
    } else if options && argument.has_prefix("-") && argument != "-" {
      raise MakeError(
        @args.with_help_hint("make", "unsupported option '\{argument}'"),
      )
    } else {
      match @syntax.parse_assignment(argument) {
        Some(assignment) => cli_assignments.push(assignment)
        None => targets.push(file_name(argument))
      }
    }
    index += 1
  }
  let level = makelevel(environment_variables)
  let output = MakeOutput::new(
    cwd,
    level,
    print_directory.unwrap_or(!silent && (!directories.is_empty() || level > 0)),
  )
  defer @async.protect_from_cancel(() => output.leave())
  errdefer @async.protect_from_cancel(() => output.enter())
  for requested in directories {
    let directory = path_in(cwd, requested)
    let kind = @fs.kind(directory) catch {
      @os_error.OsError(NotFound, ..) =>
        raise MakeError("*** \{requested}: No such file or directory.  Stop.")
      @os_error.OsError(NotDirectory, ..) =>
        raise MakeError("*** \{requested}: Not a directory.  Stop.")
      err => raise err
    }
    if kind != Directory {
      raise MakeError("*** \{requested}: Not a directory.  Stop.")
    }
    cwd = @fs.realpath(directory)
  }
  output.cwd = cwd
  let variables : Map[String, Variable] = Map([])
  for name, value in original_environment {
    if name != "SHELL" && (value != "" || name == ".SHELLFLAGS") {
      validate_special_assignment(name, "=", value)
    }
    variables[name] = { value, immediate: false, origin: Environment, }
  }
  // GNU ignores an inherited SHELL as an interpreter selector, while children
  // still receive its original environment value unless SHELL is exported.
  variables["SHELL"] = { value: "/bin/sh", immediate: false, origin: File, }
  if !variables.contains(".SHELLFLAGS") {
    variables[".SHELLFLAGS"] = {
      value: "-c",
      immediate: true,
      origin: Default,
    }
  }
  variables["MAKEFLAGS"] = {
    value: decoded_flags,
    immediate: true,
    origin: File,
  }
  let invocation = @env.args().get(0).unwrap_or("make")
  let own_path = path_in(@env.current_dir().unwrap_or("."), invocation)
  let quoted_path = "'" + own_path.replace_all(old="'", new="'\\''") + "'"
  variables["MAKE"] = {
    value: if invocation.has_suffix(".wasm") {
      "moonrun " + quoted_path + " --"
    } else {
      quoted_path
    },
    immediate: true,
    origin: Default,
  }
  variables["MAKELEVEL"] = {
    value: level.to_string(),
    origin: Environment,
    immediate: true,
  }
  variables["CURDIR"] = { value: cwd, immediate: true, origin: File, }
  if !targets.is_empty() {
    variables["MAKECMDGOALS"] = {
      value: targets.join(" "),
      immediate: true,
      origin: Default,
    }
  }
  let command_line_variables : Set[String] = Set([])
  let database : Database = {
    original: original_environment,
    warn_undefined,
    cwd,
    variables,
    environment_overrides,
    exported: ExportPolicy::new(original_environment.keys().collect()),
    rules: {},
    default_target: None,
    secondary_expansion: false,
    private_names: Set([]),
    invocation_level: 0,
    serial_children: true,
  }
  for name in ["SHELL", ".SHELLFLAGS", "MAKE"] {
    database.exported.defaults.insert(name)
  }
  if original_environment.contains("SHELL") {
    database.exported.remove("SHELL")
  }
  for (raw_name, operator, value) in cli_assignments {
    let name = expand(
      raw_name,
      variables,
      {},
      0,
      cwd~,
      exported=database.exported,
    )
    if operator == "?=" && variables.contains(name) {
      continue
    }
    assign_resolved_variable(database, name, operator, value, CommandLine)
    command_line_variables.insert(name)
    if name != "SHELL" && default_export_name(name) {
      database.exported.add(name)
    }
  }
  database.invocation_level = makelevel(variables)
  let authentication = if explicit_jobs {
    None
  } else {
    inherited.authentication
  }
  database.serial_children = authentication is None
  let short_flags = StringBuilder()
  if always_make {
    short_flags.write_char('B')
  }
  if environment_overrides {
    short_flags.write_char('e')
  }
  if ignore_errors {
    short_flags.write_char('i')
  }
  if keep_going {
    short_flags.write_char('k')
  }
  if dry_run {
    short_flags.write_char('n')
  }
  if question {
    short_flags.write_char('q')
  }
  if silent {
    short_flags.write_char('s')
  }
  if print_directory == Some(true) {
    short_flags.write_char('w')
  }
  let propagated_flags = [short_flags.to_string()]
  for path in search_path {
    propagated_flags.push(escape_makeflag("-I" + path))
  }
  match authentication {
    Some(value) => {
      propagated_flags.push("-j")
      propagated_flags.push(escape_makeflag("--jobserver-auth=" + value))
    }
    // Without a public FIFO creation API this process cannot create a GNU
    // jobserver. Recursive children keep one job per already occupied slot.
    None if explicit_jobs || jobs != DEFAULT_J =>
      propagated_flags.push(
        if jobs == 0 {
          "-j"
        } else {
          "-j" + jobs.to_string()
        },
      )
    None => ()
  }
  if print_directory == Some(false) {
    propagated_flags.push("--no-print-directory")
  }
  for text in evaluations {
    propagated_flags.push(escape_makeflag("--eval=" + text))
  }
  if !command_line_variables.is_empty() {
    propagated_flags.push("--")
    for name in command_line_variables.to_array().rev_iter() {
      let variable = variables[name]
      let assignment = if variable.immediate {
        name + ":=" + variable.value
      } else {
        name + "=" + variable.value
      }
      propagated_flags.push(escape_makeflag(assignment))
    }
  }
  variables["MAKEFLAGS"] = {
    value: propagated_flags.join(" "),
    origin: File,
    immediate: true,
  }
  database.exported.add("MAKEFLAGS")
  read_inputs(database, requested_files, evaluations, search_path)
  database.exported.finish_reading()
  let requested_targets = if targets.is_empty() {
    match database.default_target {
      Some(value) => [value]
      None if variables["MAKEFILE_LIST"].value == "" =>
        raise MakeError(
          "*** No targets specified and no makefile found.  Stop.",
        )
      None => raise MakeError("*** No targets.  Stop.")
    }
  } else {
    targets
  }
  let final_flags = parse_makeflags(
    lookup_variable(
      "MAKEFLAGS",
      variables,
      {},
      0,
      cwd~,
      exported=database.exported,
      state=database.expansion(),
    ),
  )
  let final_authentication = if explicit_jobs {
    None
  } else {
    match final_flags.authentication {
      Some(value) => Some(value)
      None => authentication
    }
  }
  database.serial_children = final_authentication is None
  let jobserver = match final_authentication {
    Some(value) => Some(Jobserver::open(value))
    None => None
  }
  defer (if jobserver is Some(server) { server.close() })
  let settings : Settings = apply_makefile_flags(
    {
      touch,
      trace,
      symlink_times,
      jobs,
      jobserver,
      expansion_lock: @async.Mutex(),
      cwd,
      silent,
      dry_run,
      always_make,
      keep_going,
      new_files,
      old_files,
      ignore_errors,
      question,
      output,
    },
    final_flags.options,
  )
  if settings.jobs != 1 && (synchronize || limit_load) {
    raise MakeError(
      "output synchronization and load limits require a serial build",
    )
  }
  let status = build_targets(
    requested_targets,
    database.target_scope(),
    settings,
  )
  if print_database {
    @stdio.stdout.text.write("\n# Variables\n")
    for name, variable in database.variables {
      @stdio.stdout.text.write(
        name +
        (if variable.immediate { " := " } else { " = " }) +
        variable.value +
        "\n",
      )
    }
    @stdio.stdout.text.write("\n# Files\n")
    for name, rule in database.rules {
      @stdio.stdout.text.write(name + ": " + rule.dependencies.join(" ") + "\n")
      for recipe in rule.recipes {
        @stdio.stdout.text.write("\t" + recipe.text + "\n")
      }
    }
  }
  status
}

///|
pub async fn run_main() -> Unit {
  let status = run(@env.args()[1:].to_owned()) catch {
    RecursiveDefinition(file, line, name) => {
      let location = if file == "<builtin>" {
        "make"
      } else {
        "\{file}:\{line}"
      }
      @stdio.stderr.text.write(
        "\{location}: *** Recursive variable '\{name}' references itself (eventually).  Stop.\n",
      )
      2
    }
    FatalExpansion(message) => {
      @stdio.stderr.text.write(message + "\n")
      2
    }
    ExpansionFailure(message) => {
      @stdio.stderr.text.write("make: \{message}\n")
      2
    }
    MakeError(message) => {
      if message == "unexpected endif" {
        @stdio.stderr.text.write("Makefile:1: *** extraneous 'endif'.  Stop.\n")
      } else {
        @stdio.stderr.text.write("make: \{message}\n")
      }
      2
    }
    err => {
      @stdio.stderr.text.write("make: \{err}\n")
      2
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
