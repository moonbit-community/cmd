///|
priv suberror MakeError {
  MakeError(String)
}

///|
priv enum Origin {
  Default
  Environment
  EnvironmentOverride
  CommandLine
  File
  Definition(String, Int32)
}

///|
priv struct Variable {
  origin : Origin
  value : String
  immediate : Bool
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
  warn_undefined : Bool
  cwd : String
  variables : Map[String, Variable]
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
async fn conditional_value(line : String, database : Database) -> Bool {
  if line.has_prefix("ifdef ") {
    let name = line[6:].trim().to_owned()
    let value = lookup_variable(
      name,
      database.variables,
      {},
      0,
      cwd=database.cwd,
      exported=database.exported,
      state=database.expansion(),
    )
    value != ""
  } else if line.has_prefix("ifndef ") {
    let name = line[7:].trim().to_owned()
    let value = lookup_variable(
      name,
      database.variables,
      {},
      0,
      cwd=database.cwd,
      exported=database.exported,
      state=database.expansion(),
    )
    value == ""
  } else {
    let negated = line.has_prefix("ifneq ")
    let prefix = if negated { "ifneq " } else { "ifeq " }
    if !line.has_prefix(prefix) {
      false
    } else {
      let rest = line[prefix.length():].trim()
      let rest = if rest.has_prefix("(") && rest.has_suffix(")") {
        rest[1:rest.length() - 1].to_owned()
      } else {
        rest.to_owned()
      }
      let parts : Array[String] = rest
        .split(",")
        .map(x => x.trim().to_owned())
        .collect()
      let equal = if parts.length() == 2 {
        let left = expand(
          parts[0],
          database.variables,
          {},
          0,
          cwd=database.cwd,
          exported=database.exported,
          state=database.expansion(),
        )
        let right = expand(
          parts[1],
          database.variables,
          {},
          0,
          cwd=database.cwd,
          exported=database.exported,
          state=database.expansion(),
        )
        left == right
      } else {
        false
      }
      if negated {
        !equal
      } else {
        equal
      }
    }
  }
}

///|
async fn lookup_variable(
  name : String,
  variables : Map[String, Variable],
  automatic : Map[String, String],
  depth : Int32,
  cwd~ : String = @env.current_dir().unwrap_or("."),
  exported~ : ExportPolicy = ExportPolicy::new([]),
  state~ : Expansion = Expansion::new(),
) -> String {
  if automatic.get(name) is Some(value) {
    return value
  }
  match variables.get(name) {
    Some({ value, immediate: true, .. }) => value
    Some({ value, immediate: false, origin, }) => {
      if state.active.contains(name) {
        if state.environment_depth > 0 {
          return state.original.get(name).unwrap_or("")
        }
        if origin is Definition(file, line) && file != "<builtin>" {
          raise RecursiveDefinition(file, line, name)
        }
        if state.location is Some((file, line)) {
          raise RecursiveDefinition(file, line, name)
        }
        if origin is Definition(_, _) {
          raise RecursiveDefinition("<builtin>", 0, name)
        }
        raise MakeError("recursive variable '\{name}' references itself")
      }
      state.active.insert(name)
      defer state.active.remove(name)
      expand(value, variables, automatic, depth + 1, cwd~, exported~, state~)
    }
    None => {
      if state.warn_undefined {
        let prefix = match state.location {
          Some((file, line)) => "\{file}:\{line}: "
          None => "make: "
        }
        @stdio.stderr.write("\{prefix}warning: undefined variable '\{name}'\n")
      }
      ""
    }
  }
}

///|
async fn expand(
  value : String,
  variables : Map[String, Variable],
  automatic : Map[String, String],
  depth : Int32,
  cwd~ : String = @env.current_dir().unwrap_or("."),
  exported~ : ExportPolicy = ExportPolicy::new([]),
  state~ : Expansion = Expansion::new(),
) -> String {
  if depth > 64 {
    raise MakeError("variable expansion exceeds the recursion limit")
  }
  let chars : Array[Char] = value.iter().collect()
  let output = StringBuilder()
  let mut index = 0
  while index < chars.length() {
    if chars[index] != '$' {
      output.write_char(chars[index])
      index += 1
      continue
    }
    if index + 1 >= chars.length() {
      output.write_char('$')
      break
    }
    match chars[index + 1] {
      '$' => {
        output.write_char('$')
        index += 2
      }
      '(' | '{' as open => {
        let close = if open == '(' { ')' } else { '}' }
        let mut end = index + 2
        let mut nesting = 1
        while end < chars.length() {
          if chars[end] == open {
            nesting += 1
          }
          if chars[end] == close {
            nesting -= 1
            if nesting == 0 {
              break
            }
          }
          end += 1
        }
        if end >= chars.length() {
          raise MakeError("unterminated variable reference")
        }
        let name = String::from_array(chars[index + 2:end])
        reject_unsupported_function(name)
        if make_function_name(name) == Some("shell") {
          let script = expand(
            name[6:].to_owned(),
            variables,
            automatic,
            depth + 1,
            cwd~,
            exported~,
            state~,
          )
          output.write_string(
            shell_result(
              script,
              variables,
              automatic,
              depth,
              cwd,
              exported,
              state,
              trim_newlines=true,
            ),
          )
        } else if make_function_name(name) is Some(function) &&
          function_arity(function) is Some((min_args, max_args)) {
          let raw = @syntax.trim_make_space_start(
            name[function.length():].to_owned(),
          )
          let arguments = function_arguments(raw, open, close, max_args)
          if arguments.length() < min_args {
            raise MakeError(
              "insufficient number of arguments (" +
              arguments.length().to_string() +
              ") to function '" +
              function +
              "'",
            )
          }
          async fn evaluate(
            text : String,
            scope : Map[String, String],
          ) -> String {
            expand(text, variables, scope, depth + 1, cwd~, exported~, state~)
          }
          output.write_string(
            evaluate_function(
              function, arguments, variables, automatic, cwd, evaluate,
            ),
          )
        } else {
          let variable = expand(
            name,
            variables,
            automatic,
            depth + 1,
            cwd~,
            exported~,
            state~,
          )
          let substitution = match variable.split_once(":") {
            Some((key, tail)) =>
              tail
              .split_once("=")
              .map(pair => {
                (key.to_owned(), pair.0.to_owned(), pair.1.to_owned())
              })
            None => None
          }
          let key = match substitution {
            Some((key, _, _)) => key
            None => variable
          }
          let value = lookup_variable(
            key,
            variables,
            automatic,
            depth,
            cwd~,
            exported~,
            state~,
          )
          output.write_string(
            match substitution {
              None => value
              Some((_, from, to)) => {
                let pattern = PercentPattern::parse(from)
                if pattern.suffix is None {
                  replace_words(
                    { prefix: "", suffix: Some(pattern.prefix), },
                    "%" + to,
                    value,
                  )
                } else {
                  replace_words(pattern, to, value)
                }
              }
            },
          )
        }
        index = end + 1
      }
      char => {
        output.write_string(
          lookup_variable(
            char.to_string(),
            variables,
            automatic,
            depth,
            cwd~,
            exported~,
            state~,
          ),
        )
        index += 2
      }
    }
  }
  output.to_string()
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
async fn assign_resolved_variable(
  database : Database,
  name : String,
  operator : String,
  value : String,
  origin : Origin,
) -> Unit {
  if !@syntax.valid_variable_name(name) {
    raise MakeError("invalid expanded variable name '\{name}'")
  }
  let variables = database.variables
  if variables.get(name) is Some(previous) {
    if operator == "?=" {
      return
    }
    if !(origin is CommandLine) {
      match previous.origin {
        CommandLine | EnvironmentOverride => return
        Environment if database.environment_overrides => {
          // GNU promotes an inherited value only when an assignment competes with it.
          variables[name] = { ..previous, origin: EnvironmentOverride, }
          return
        }
        _ => ()
      }
    }
  }
  let state = database.expansion(
    location=match origin {
      Definition(file, line) => Some((file, line))
      _ => None
    },
  )
  validate_special_assignment(name, operator, value)
  match operator {
    "!=" => {
      let script = expand(
        value,
        variables,
        {},
        0,
        cwd=database.cwd,
        exported=database.exported,
        state~,
      )
      variables[name] = {
        value: shell_result(
          script,
          variables,
          {},
          0,
          database.cwd,
          database.exported,
          state,
          trim_newlines=false,
        ),
        immediate: false,
        origin,
      }
    }
    ":=" | "::=" | ":::=" => {
      let expanded = expand(
        value,
        variables,
        {},
        0,
        cwd=database.cwd,
        exported=database.exported,
        state~,
      )
      variables[name] = {
        value: if operator == ":::=" {
          expanded.replace_all(old="$", new="$$")
        } else {
          expanded
        },
        immediate: operator != ":::=",
        origin,
      }
    }
    "+=" =>
      match variables.get(name) {
        Some(previous) => {
          let separator = if previous.value == "" || value == "" {
            ""
          } else {
            " "
          }
          variables[name] = {
            value: previous.value +
            separator +
            (if previous.immediate {
              expand(
                value,
                variables,
                {},
                0,
                cwd=database.cwd,
                exported=database.exported,
                state~,
              )
            } else {
              value
            }),
            immediate: previous.immediate,
            origin,
          }
        }
        None => variables[name] = { value, immediate: false, origin, }
      }
    _ => variables[name] = { value, immediate: false, origin, }
  }
  database.exported.defaults.remove(name)
}

///|
async fn parse_makefile(
  contents : String,
  database : Database,
  source : String,
  depth : Int32,
  include_dirs~ : Array[String] = [],
) -> Unit {
  if depth > 64 {
    raise MakeError("include nesting exceeds the recursion limit")
  }
  let mut current_rules : Array[Rule] = []
  let mut current_groups : Array[Prerequisites] = []
  let active : Array[Bool] = [true]
  for
    (line_number, source_line) in (@syntax.logical_lines(contents) catch {
      @syntax.ParseError(message) => raise MakeError(message)
    }) {
    let directive = @syntax.remove_comment(source_line).trim().to_owned()
    if directive.has_prefix("ifeq ") ||
      directive.has_prefix("ifneq ") ||
      directive.has_prefix("ifdef ") ||
      directive.has_prefix("ifndef ") {
      active.push(
        active.last().unwrap_or(false) && conditional_value(directive, database),
      )
      current_rules = []
      continue
    }
    if directive == "else" {
      if active.length() <= 1 {
        raise MakeError("unexpected else")
      }
      let previous = active.pop().unwrap()
      active.push(active.last().unwrap_or(false) && !previous)
      current_rules = []
      continue
    }
    if directive == "endif" {
      if active.length() <= 1 {
        raise MakeError("unexpected endif")
      }
      ignore(active.pop())
      current_rules = []
      continue
    }
    if !active.last().unwrap_or(false) {
      continue
    }
    if source_line.has_prefix("\t") {
      if current_rules.is_empty() {
        raise MakeError("recipe without a target at line \{line_number}")
      }
      let recipe = source_line[1:].to_owned()
      for index, rule in current_rules {
        add_recipe(rule, current_groups[index], {
          text: recipe,
          source,
          line_number,
        })
      }
      continue
    }
    current_rules = []
    current_groups = []
    let line = @syntax.trim_make_space_start(
      @syntax.remove_comment(source_line),
    )
    if line.trim().is_empty() {
      continue
    }
    if make_function_name(line)
      is Some("include" | "-include" | "sinclude" as directive) {
      let expanded = expand(
        line[directive.length():].to_owned(),
        database.variables,
        {},
        0,
        cwd=database.cwd,
        exported=database.exported,
        state=database.expansion(),
      )
      for raw in @syntax.split_words(expanded) {
        let name = file_name(raw)
        match read_makefile(database.cwd, name, include_dirs) {
          Some((file, text)) => {
            record_makefile(database, file)
            parse_makefile(text, database, name, depth + 1, include_dirs~)
          }
          None if directive == "include" => {
            let location = if source == "<builtin>" {
              "make"
            } else {
              "\{source}:\{line_number}"
            }
            raise missing_makefile(name, location)
          }
          None => ()
        }
      }
      continue
    }
    let assignment = if export_directive(line) is Some((exporting, contents)) {
      if contents.is_empty() {
        database.exported.all = exporting
        continue
      }
      match export_assignment(contents, exporting) {
        Some((name, operator, value, flag)) =>
          Some((name, operator, value, Some(flag)))
        None => {
          let names = expand(
            contents,
            database.variables,
            {},
            0,
            cwd=database.cwd,
            exported=database.exported,
            state=database.expansion(),
          )
          for name in @syntax.split_words(names) {
            mark_export(database, name, exporting)
          }
          continue
        }
      }
    } else {
      @syntax.parse_assignment(line).map(a => (a.0, a.1, a.2, None))
    }
    if assignment is Some((name, operator, value, exporting)) {
      let name = expand(
        name,
        database.variables,
        {},
        0,
        cwd=database.cwd,
        exported=database.exported,
        state=database.expansion(),
      )
      assign_resolved_variable(
        database,
        name,
        operator,
        value,
        Definition(source, line_number),
      )
      if exporting is Some(flag) {
        mark_export(database, name, flag)
      }
      continue
    }
    let (rule_line, inline_recipe) = @syntax.split_inline_recipe(source_line)
    let rule_line = @syntax.remove_comment(rule_line).trim_start().to_owned()
    guard @syntax.split_rule_separator(rule_line, ':')
      is Some((targets_text, deps_text)) else {
      if source == "<builtin>" {
        raise MakeError("*** missing separator.  Stop.")
      }
      raise MakeError("expected a rule or assignment at line \{line_number}")
    }
    if deps_text.has_prefix(":") {
      raise MakeError(
        "double-colon rules are outside the supported make profile",
      )
    }
    if @syntax.parse_assignment(deps_text.trim_start().to_owned()) is Some(_) {
      raise MakeError(
        "target-specific variables are outside the supported make profile",
      )
    }
    if targets_text.trim_end().has_suffix("&") {
      raise MakeError("grouped targets are outside the supported make profile")
    }
    if @syntax.split_rule_separator(deps_text, '|') is Some(_) {
      raise MakeError(
        "order-only prerequisites are outside the supported make profile",
      )
    }
    let static_pattern = @syntax.split_rule_separator(deps_text, ':')
    let prerequisite_text = match static_pattern {
      Some((pattern, prerequisites)) if pattern.trim().contains("%") =>
        prerequisites
      _ => deps_text
    }
    let targets = @syntax.split_words(
      expand(
        targets_text,
        database.variables,
        {},
        0,
        cwd=database.cwd,
        exported=database.exported,
        state=database.expansion(),
      ),
    ).map(file_name)
    validate_rule_words(targets, [])
    let dependency_text = expand(
      prerequisite_text,
      database.variables,
      {},
      0,
      cwd=database.cwd,
      exported=database.exported,
      state=database.expansion(),
    )
    let dependencies = @syntax.split_words(dependency_text).map(file_name)
    validate_rule_words(targets, dependencies)
    if targets.is_empty() {
      raise MakeError("rule has no target at line \{line_number}")
    }
    if targets == [".SECONDEXPANSION"] {
      database.secondary_expansion = true
      continue
    }
    if targets == [".PHONY"] {
      for target in dependencies {
        match database.rules.get(target) {
          Some(rule) => rule.phony = true
          None =>
            database.rules[target] = {
              target,
              dependencies: [],
              groups: [],
              recipes: [],
              phony: true,
              stem: None,
            }
        }
      }
      continue
    }
    for target in targets {
      if target == ".EXPORT_ALL_VARIABLES" {
        database.exported.target_all = true
      }
      let (dependencies, stem) = match static_pattern {
        Some((pattern, _)) if pattern.trim().contains("%") => {
          let pattern = pattern.trim().to_owned()
          match @syntax.pattern_match(pattern, target) {
            Some(stem) =>
              (dependencies.map(dep => replace_stem(dep, stem)), Some(stem))
            None => (dependencies.copy(), None)
          }
        }
        _ => (dependencies.copy(), None)
      }
      let group : Prerequisites = {
        text: match stem {
          Some(stem) => replace_stems(dependency_text, stem)
          None => dependency_text
        },
        secondary: database.secondary_expansion && dependency_text.contains("$"),
        has_recipe: false,
        stem,
      }
      let rule = match database.rules.get(target) {
        Some(existing) => {
          existing.dependencies.append(dependencies)
          existing.groups.push(group)
          if stem is Some(value) {
            existing.stem = Some(value)
          }
          existing
        }
        None => {
          let created : Rule = {
            target,
            dependencies: dependencies.copy(),
            groups: [group],
            recipes: [],
            phony: false,
            stem,
          }
          database.rules[target] = created
          created
        }
      }
      if database.default_target is None && !target.has_prefix(".") {
        database.default_target = Some(target)
      }
      current_rules.push(rule)
      current_groups.push(group)
      if inline_recipe is Some(recipe) {
        add_recipe(rule, group, { text: recipe, source, line_number, })
      }
    }
  }
  if active.length() != 1 {
    raise MakeError("missing endif")
  }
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
  async fn timestamp(path : String) -> (Int64, Int32) {
    let stamp = @fs.mtime(path)
    if symlink_times {
      let link = @fs.mtime(path, follow_symlink=false)
      if link > stamp {
        return link
      }
    }
    stamp
  }
  let (left_s, left_ns) = timestamp(left)
  let (right_s, right_ns) = timestamp(right)
  left_s > right_s || (left_s == right_s && left_ns > right_ns)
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
fn positive_job_count(value : String) -> Bool {
  if value.is_empty() || value.iter().any(char => char < '0' || char > '9') {
    return false
  }
  let count = @string.parse_int(value) catch { _ => return false }
  count > 0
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
  let inherited_flags = makeflag_words(decoded_flags)
  let inherited_arguments = command_arguments(
    inherited_make_arguments(inherited_flags, include_assignments=false),
  )
  let arguments = inherited_arguments + command_arguments(arguments)
  let new_files : Set[String] = Set([])
  let old_files : Set[String] = Set([])
  let mut options = true
  let targets : Array[String] = []
  let cli_assignments = inherited_make_assignments(inherited_flags)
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
      if index + 1 < arguments.length() &&
        positive_job_count(arguments[index + 1]) {
        index += 1
        jobs = @string.parse_int(arguments[index])
      }
    } else if options && argument.has_prefix("--jobs=") {
      explicit_jobs = index >= inherited_arguments.length()
      let value = argument[7:].to_owned()
      if !positive_job_count(value) {
        raise MakeError("the '-j' option requires a positive integer")
      }
      jobs = @string.parse_int(value)
    } else if options && argument.has_prefix("-j") && argument.length() > 2 {
      explicit_jobs = index >= inherited_arguments.length()
      if !positive_job_count(argument[2:].to_owned()) {
        raise MakeError("the '-j' option requires a positive integer")
      }
      jobs = @string.parse_int(argument[2:])
    } else if options && metadata_option_matches("version", argument) {
      @stdio.stdout.write("make \{MODULE_VERSION}\n")
      return 0
    } else if options && metadata_option_matches("help", argument) {
      @stdio.stdout.write(metadata_help())
      return 0
    } else if options && argument.has_prefix("-") && argument != "-" {
      raise MakeError("unsupported option '\{argument}'")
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
      @os_error.OSError(_) as err if err.is_ENOENT() =>
        raise MakeError("*** \{requested}: No such file or directory.  Stop.")
      @os_error.OSError(_) as err if err.is_ENOTDIR() =>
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
  let command_line_variables : Array[String] = []
  let database : Database = {
    warn_undefined,
    cwd,
    variables,
    environment_overrides,
    exported: ExportPolicy::new(original_environment.keys().collect()),
    rules: {},
    default_target: None,
    secondary_expansion: false,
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
    if !command_line_variables.contains(name) {
      command_line_variables.push(name)
    }
    if name != "SHELL" && default_export_name(name) {
      database.exported.add(name)
    }
  }
  database.invocation_level = makelevel(variables)
  let authentication = if explicit_jobs {
    None
  } else {
    inherited_jobserver(inherited_flags)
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
    for name in command_line_variables.rev_iter() {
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
  let final_flags = makeflag_words(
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
    match inherited_jobserver(final_flags) {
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
    inherited_make_arguments(final_flags, include_assignments=false),
  )
  if settings.jobs != 1 && (synchronize || limit_load) {
    raise MakeError(
      "output synchronization and load limits require a serial build",
    )
  }
  let status = build_targets(requested_targets, database, settings)
  if print_database {
    @stdio.stdout.write("\n# Variables\n")
    for name, variable in database.variables {
      @stdio.stdout.write(
        name +
        (if variable.immediate { " := " } else { " = " }) +
        variable.value +
        "\n",
      )
    }
    @stdio.stdout.write("\n# Files\n")
    for name, rule in database.rules {
      @stdio.stdout.write(name + ": " + rule.dependencies.join(" ") + "\n")
      for recipe in rule.recipes {
        @stdio.stdout.write("\t" + recipe.text + "\n")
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
      @stdio.stderr.write(
        "\{location}: *** Recursive variable '\{name}' references itself (eventually).  Stop.\n",
      )
      2
    }
    ExpansionFailure(message) => {
      @stdio.stderr.write("make: \{message}\n")
      2
    }
    MakeError(message) => {
      if message == "unexpected endif" {
        @stdio.stderr.write("Makefile:1: *** extraneous 'endif'.  Stop.\n")
      } else {
        @stdio.stderr.write("make: \{message}\n")
      }
      2
    }
    err => {
      @stdio.stderr.write("make: \{err}\n")
      2
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
