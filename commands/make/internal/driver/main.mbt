///|
priv suberror MakeError {
  MakeError(String)
}

///|
priv struct Variable {
  value : String
  immediate : Bool
}

///|
priv struct Rule {
  target : String
  dependencies : Array[String]
  groups : Array[Prerequisites]
  recipes : Array[String]
  mut phony : Bool
  mut stem : String?
}

///|
priv struct Database {
  cwd : String
  variables : Map[String, Variable]
  command_line_variables : Map[String, Bool]
  exported : ExportPolicy
  rules : Map[String, Rule]
  mut default_target : String?
  mut secondary_expansion : Bool
  mut invocation_level : Int32
  mut serial_children : Bool
}

///|
priv struct Settings {
  jobs : Int32
  jobserver : Jobserver?
  expansion_lock : @async.Mutex
  cwd : String
  silent : Bool
  dry_run : Bool
  always_make : Bool
  keep_going : Bool
  what_if : Map[String, Bool]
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
    Some({ value, immediate: true, }) => value
    Some({ value, immediate: false, }) => {
      if state.active.contains(name) {
        if state.environment_depth > 0 {
          return state.original.get(name).unwrap_or("")
        }
        raise MakeError("recursive variable '\{name}' references itself")
      }
      state.active.insert(name)
      defer state.active.remove(name)
      expand(value, variables, automatic, depth + 1, cwd~, exported~, state~)
    }
    None => ""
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
async fn assign_variable(
  database : Database,
  name : String,
  operator : String,
  value : String,
) -> Unit {
  let state = database.expansion()
  let name = expand(
    name,
    database.variables,
    {},
    0,
    cwd=database.cwd,
    exported=database.exported,
    state~,
  )
  assign_resolved_variable(database, name, operator, value)
}

///|
async fn assign_resolved_variable(
  database : Database,
  name : String,
  operator : String,
  value : String,
) -> Unit {
  let state = database.expansion()
  if !@syntax.valid_variable_name(name) {
    raise MakeError("invalid expanded variable name '\{name}'")
  }
  if database.command_line_variables.contains(name) {
    return
  }
  let variables = database.variables
  if operator == "?=" && variables.contains(name) {
    return
  }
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
      }
    }
    "?=" =>
      if !variables.contains(name) {
        variables[name] = { value, immediate: false, }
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
          }
        }
        None => variables[name] = { value, immediate: false, }
      }
    _ => variables[name] = { value, immediate: false, }
  }
  database.exported.defaults.remove(name)
}

///|
async fn parse_makefile(
  contents : String,
  database : Database,
  source_directory : String,
  depth : Int32,
) -> Unit {
  if depth > 64 {
    raise MakeError("include nesting exceeds the recursion limit")
  }
  let mut current_rules : Array[Rule] = []
  let mut current_groups : Array[Prerequisites] = []
  let active : Array[Bool] = [true]
  for
    line_number, source_line in (@syntax.logical_lines(contents) catch {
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
        raise MakeError("recipe without a target at line \{line_number + 1}")
      }
      let recipe = source_line[1:].to_owned()
      for index, rule in current_rules {
        add_recipe(rule, current_groups[index], recipe)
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
    if line.has_prefix("include ") ||
      line.has_prefix("-include ") ||
      line.has_prefix("sinclude ") {
      let optional = line.has_prefix("-include ") ||
        line.has_prefix("sinclude ")
      let names = if line.has_prefix("-include ") {
        line[9:].to_owned()
      } else if line.has_prefix("sinclude ") {
        line[9:].to_owned()
      } else {
        line[8:].to_owned()
      }
      let expanded = expand(
        names,
        database.variables,
        {},
        0,
        cwd=database.cwd,
        exported=database.exported,
        state=database.expansion(),
      )
      for name in @syntax.split_words(expanded) {
        let included = path_in(source_directory, name)
        if @fs.exists(included) {
          parse_makefile(
            @fs.read_file(included).text(),
            database,
            @path.Path(included).dirname().to_string(),
            depth + 1,
          )
        } else if !optional {
          raise MakeError("included makefile not found: \{name}")
        }
      }
      continue
    }
    if export_directive(line) is Some((exporting, contents)) {
      if contents.is_empty() {
        database.exported.all = exporting
        continue
      }
      match export_assignment(contents, exporting) {
        Some((name, operator, value, exporting)) => {
          let name = expand(
            name,
            database.variables,
            {},
            0,
            cwd=database.cwd,
            exported=database.exported,
            state=database.expansion(),
          )
          assign_resolved_variable(database, name, operator, value)
          mark_export(database, name, exporting)
        }
        _ =>
          for
            name in @syntax.split_words(
              expand(
                contents,
                database.variables,
                {},
                0,
                cwd=database.cwd,
                exported=database.exported,
                state=database.expansion(),
              ),
            ) {
            mark_export(database, name, exporting)
          }
      }
      continue
    }
    if @syntax.parse_assignment(line) is Some((name, operator, value)) {
      assign_variable(database, name, operator, value)
      continue
    }
    let (rule_line, inline_recipe) = @syntax.split_inline_recipe(source_line)
    let rule_line = @syntax.remove_comment(rule_line).trim_start().to_owned()
    guard @syntax.split_rule_separator(rule_line, ':')
      is Some((targets_text, deps_text)) else {
      raise MakeError(
        "expected a rule or assignment at line \{line_number + 1}",
      )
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
    )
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
    let dependencies = @syntax.split_words(dependency_text)
    validate_rule_words(targets, dependencies)
    if targets.is_empty() {
      raise MakeError("rule has no target at line \{line_number + 1}")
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
        add_recipe(rule, group, recipe)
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
async fn newer(left : String, right : String) -> Bool {
  let (left_s, left_ns) = @fs.mtime(left)
  let (right_s, right_ns) = @fs.mtime(right)
  left_s > right_s || (left_s == right_s && left_ns > right_ns)
}

///|
async fn command_environment(
  database : Database,
  automatic~ : Map[String, String] = Map([]),
) -> Map[String, String] {
  let result : Map[String, String] = Map([])
  let state = database.expansion()
  if state.original.get("SHELL") is Some(shell) {
    result["SHELL"] = shell
  }
  for name in database.exported.names(database.variables) {
    if database.variables.contains(name) {
      result[name] = lookup_variable(
        name,
        database.variables,
        automatic,
        0,
        cwd=database.cwd,
        exported=database.exported,
        state~,
      )
    }
  }
  result["MAKELEVEL"] = (database.invocation_level + 1).to_string()
  if database.serial_children && result.get("MAKEFLAGS") is Some(flags) {
    result["MAKEFLAGS"] = serial_child_flags(flags)
  }
  if result.get("MAKEFLAGS") is Some(flags) {
    result["MAKEFLAGS"] = flags.replace_all(old="$", new="$$")
  }
  result
}

///|
async fn default_makefile(cwd : String) -> String {
  for candidate in ["GNUmakefile", "makefile", "Makefile"] {
    if @fs.exists(path_in(cwd, candidate)) {
      return candidate
    }
  }
  raise MakeError("no Makefile found")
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
async fn run(arguments : Array[String]) -> Unit {
  let requested_files : Array[String] = []
  let mut cwd = @env.current_dir().unwrap_or(".")
  let directories : Array[String] = []
  let mut silent = false
  let mut dry_run = false
  let mut always_make = false
  let mut keep_going = false
  let mut jobs = DEFAULT_J
  let mut explicit_jobs = false
  let original_environment = @process.default_environment()
  let environment_variables : Map[String, Variable] = Map([])
  for name, value in original_environment {
    environment_variables[name] = { value, immediate: name != "MAKEFLAGS", }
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
  let inherited_arguments = inherited_make_arguments(
    inherited_flags,
    include_assignments=false,
  )
  let arguments = inherited_arguments + command_arguments(arguments)
  let touch_targets : Map[String, Bool] = Map([])
  let mut options = true
  let targets : Array[String] = []
  let cli_assignments = inherited_make_assignments(inherited_flags)
  let mut index = 0
  while index < arguments.length() {
    let argument = arguments[index]
    if options && argument == "--" {
      options = false
    } else if options && metadata_option_matches("file", argument) {
      if index + 1 >= arguments.length() {
        raise MakeError("\{argument} requires a file")
      }
      index += 1
      requested_files.push(arguments[index])
    } else if options && metadata_option_matches("C", argument) {
      if index + 1 >= arguments.length() {
        raise MakeError("-C requires a directory")
      }
      index += 1
      directories.push(arguments[index])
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
    } else if options && metadata_option_matches("W", argument) {
      if index + 1 >= arguments.length() {
        raise MakeError("\{argument} requires a file")
      }
      index += 1
      touch_targets[arguments[index]] = true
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
      return
    } else if options && metadata_option_matches("help", argument) {
      @stdio.stdout.write(metadata_help())
      return
    } else if options && argument.has_prefix("-") && argument != "-" {
      raise MakeError("unsupported option '\{argument}'")
    } else {
      match @syntax.parse_assignment(argument) {
        Some(assignment) => cli_assignments.push(assignment)
        None => targets.push(argument)
      }
    }
    index += 1
  }
  for requested in directories {
    let directory = path_in(cwd, requested)
    if @fs.kind(directory) != Directory {
      raise MakeError("not a directory: \{requested}")
    }
    cwd = @fs.realpath(directory)
  }
  let variables : Map[String, Variable] = Map([])
  for name, value in @process.default_environment() {
    if name != "SHELL" && (value != "" || name == ".SHELLFLAGS") {
      validate_special_assignment(name, "=", value)
    }
    variables[name] = { value, immediate: true, }
  }
  // GNU ignores an inherited SHELL as an interpreter selector, while children
  // still receive its original environment value unless SHELL is exported.
  variables["SHELL"] = { value: "/bin/sh", immediate: true, }
  if !variables.contains(".SHELLFLAGS") {
    variables[".SHELLFLAGS"] = { value: "-c", immediate: true, }
  }
  variables["MAKEFLAGS"] = { value: decoded_flags, immediate: true, }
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
  }
  variables["MAKELEVEL"] = {
    value: makelevel(variables).to_string(),
    immediate: true,
  }
  let command_line_variables : Map[String, Bool] = Map([])
  let database : Database = {
    cwd,
    variables,
    command_line_variables,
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
    command_line_variables.remove(name)
    assign_resolved_variable(database, name, operator, value)
    command_line_variables[name] = true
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
  let propagated_flags : Array[String] = []
  if silent {
    propagated_flags.push("-s")
  }
  if dry_run {
    propagated_flags.push("-n")
  }
  if always_make {
    propagated_flags.push("-B")
  }
  if keep_going {
    propagated_flags.push("-k")
  }
  match authentication {
    Some(value) => {
      propagated_flags.push("-j")
      propagated_flags.push(escape_makeflag("--jobserver-auth=" + value))
    }
    // Without a public FIFO creation API this process cannot create a GNU
    // jobserver. Recursive children keep one job per already occupied slot.
    None =>
      propagated_flags.push(
        if jobs == 0 {
          "-j"
        } else {
          "-j" + jobs.to_string()
        },
      )
  }
  if !command_line_variables.is_empty() {
    propagated_flags.push("--")
    let names = command_line_variables.keys().collect()
    names.sort()
    for name in names {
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
    immediate: true,
  }
  database.exported.add("MAKEFLAGS")
  if requested_files.is_empty() {
    requested_files.push(default_makefile(cwd))
  }
  for file in requested_files {
    if file == "-" {
      parse_makefile(@stdio.stdin.read_all().text(), database, cwd, 0)
    } else {
      let makefile = path_in(cwd, file)
      let contents = @fs.read_file(makefile) catch {
        @os_error.OSError(_) as err if err.is_ENOENT() =>
          raise MakeError("Makefile not found: \{file}")
        err => raise err
      }
      parse_makefile(
        contents.text(),
        database,
        @path.Path(makefile).dirname().to_string(),
        0,
      )
    }
  }
  database.exported.finish_reading()
  let requested_targets = if targets.is_empty() {
    match database.default_target {
      Some(value) => [value]
      None => raise MakeError("Makefile contains no targets")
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
      jobs,
      jobserver,
      expansion_lock: @async.Mutex(),
      cwd,
      silent,
      dry_run,
      always_make,
      keep_going,
      what_if: touch_targets,
    },
    inherited_make_arguments(final_flags, include_assignments=false),
  )
  build_targets(requested_targets, database, settings)
}

///|
pub async fn run_main() -> Unit {
  run(@env.args()[1:].to_owned()) catch {
    ExpansionFailure(message) => {
      @stdio.stderr.write("make: \{message}\n")
      @env.exit(2)
    }
    MakeError(message) => {
      if message == "unexpected endif" {
        @stdio.stderr.write("Makefile:1: *** extraneous 'endif'.  Stop.\n")
      } else {
        @stdio.stderr.write("make: \{message}\n")
      }
      @env.exit(2)
    }
    err => {
      @stdio.stderr.write("make: \{err}\n")
      @env.exit(2)
    }
  }
}
