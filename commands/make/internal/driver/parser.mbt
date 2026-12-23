///|
priv enum Branch {
  Then(Bool)
  Else(Bool)
}

///|
fn active(stack : Array[Branch]) -> Bool {
  match stack.last() {
    None => true
    Some(Then(enabled) | Else(enabled)) => enabled
  }
}

///|
async fn Database::expand_text(
  self : Database,
  text : String,
  location~ : (String, Int32)? = None,
) -> String {
  expand(
    text,
    self.variables,
    {},
    0,
    cwd=self.cwd,
    exported=self.exported,
    state=self.expansion(location~),
  )
}

///|
async fn conditional_value(
  keyword : String,
  expression : String,
  database : Database,
  location : (String, Int32)?,
) -> Bool {
  if keyword is ("ifdef" | "ifndef") {
    let name = database.expand_text(expression, location~)
    // ifdef tests the stored value without expanding its contents.
    let defined = database.variables.get(name) is Some({ value, .. }) &&
      !value.is_empty()
    return if keyword == "ifdef" { defined } else { !defined }
  }
  let inner = match expression[:] {
    ['(', .. body, ')'] => body.to_owned()
    _ => expression
  }
  let equal = match @syntax.split_rule_separator(inner, ',') {
    Some((left, right)) =>
      database.expand_text(left.trim_end().to_owned(), location~) ==
      database.expand_text(right.trim_start().to_owned(), location~)
    None => false
  }
  if keyword == "ifeq" {
    equal
  } else {
    !equal
  }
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
  let current : Array[(Rule, Prerequisites)] = []
  let branches : Array[Branch] = []
  for
    (line_number, source_line) in (@syntax.logical_lines(contents) catch {
      @syntax.ParseError(message) => raise MakeError(message)
    }) {
    if source_line.has_prefix("\t") {
      if !active(branches) {
        continue
      }
      if current.is_empty() {
        raise MakeError("recipe without a target at line \{line_number}")
      }
      let recipe : Recipe = {
        text: source_line[1:].to_owned(),
        source,
        line_number,
      }
      for (rule, group) in current {
        add_recipe(rule, group, recipe)
      }
      continue
    }
    let line = @syntax.trim_make_space_start(
      @syntax.remove_comment(source_line),
    )
    let directive = line.trim_end()
    if directive.is_empty() {
      continue
    }
    let keyword = make_function_name(line)
    let location = Some((source, line_number))
    if keyword is Some("ifeq" | "ifneq" | "ifdef" | "ifndef" as name) {
      let enabled = active(branches) &&
        conditional_value(
          name,
          line[name.length():].trim().to_owned(),
          database,
          location,
        )
      branches.push(Then(enabled))
      continue
    }
    if directive == "else" {
      match branches.pop() {
        None => raise MakeError("unexpected else")
        Some(Else(_)) => raise MakeError("duplicate else")
        Some(Then(taken)) => branches.push(Else(!taken && active(branches)))
      }
      continue
    }
    if directive == "endif" {
      guard branches.pop() is Some(_) else {
        raise MakeError("unexpected endif")
      }
      continue
    }
    if !active(branches) {
      continue
    }
    current.clear()
    if keyword is Some("include" | "-include" | "sinclude" as directive) {
      let expanded = database.expand_text(
        line[directive.length():].to_owned(),
        location~,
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
    if parse_definition(line, source, line_number)
      is Some({ name, operator, value, origin, exporting, private_binding, }) {
      let name = database.expand_text(name, location~)
      assign_resolved_variable(database, name, operator, value, origin)
      if private_binding {
        database.private_names.insert(name)
      }
      if exporting is Some(flag) {
        mark_export(database, name, flag)
      }
      continue
    }
    if export_directive(line) is Some((exporting, contents)) {
      if contents.is_empty() {
        database.exported.all = exporting
        continue
      }
      let names = database.expand_text(contents, location~)
      for name in @syntax.split_words(names) {
        mark_export(database, name, exporting)
      }
      continue
    }
    let (rule_line, inline_recipe) = @syntax.split_inline_recipe(source_line)
    let rule_line = @syntax.remove_comment(rule_line).trim_start().to_owned()
    guard @syntax.split_rule_separator(rule_line, ':')
      is Some((targets_text, deps_text)) else {
      if rule_line.contains("$") &&
        database.expand_text(rule_line, location~).trim().is_empty() {
        continue
      }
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
    let static_pattern = @syntax.split_rule_separator(deps_text, ':')
    let prerequisite_text = match static_pattern {
      Some((pattern, prerequisites)) if pattern.trim().contains("%") =>
        prerequisites
      _ => deps_text
    }
    let targets = @syntax.split_words(
      database.expand_text(targets_text, location~),
    ).map(file_name)
    validate_rule_words(targets, [])
    let dependency_text = database.expand_text(prerequisite_text, location~)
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
      for target in split_dependencies(dependency_text).normal {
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
            dependencies,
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
      current.push((rule, group))
      if inline_recipe is Some(recipe) {
        add_recipe(rule, group, { text: recipe, source, line_number, })
      }
    }
  }
  if !branches.is_empty() {
    raise MakeError("missing endif")
  }
}
