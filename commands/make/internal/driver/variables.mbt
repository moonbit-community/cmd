///|
priv enum Origin {
  Default
  Environment
  EnvironmentOverride
  CommandLine
  File
  Definition(String, Int32)
  Override(String, Int32)
}

///|
priv struct Variable {
  origin : Origin
  value : String
  immediate : Bool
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
      if !state.active.insert_and_check(name) {
        if state.environment_depth > 0 {
          return state.original.get(name).unwrap_or("")
        }
        if origin is (Definition(file, line) | Override(file, line)) &&
          file != "<builtin>" {
          raise RecursiveDefinition(file, line, name)
        }
        if state.location is Some((file, line)) {
          raise RecursiveDefinition(file, line, name)
        }
        if origin is (Definition(_, _) | Override(_, _)) {
          raise RecursiveDefinition("<builtin>", 0, name)
        }
        raise MakeError("recursive variable '\{name}' references itself")
      }
      defer state.active.remove(name)
      expand(value, variables, automatic, depth + 1, cwd~, exported~, state~)
    }
    None => {
      if state.warn_undefined {
        let prefix = match state.location {
          Some((file, line)) => "\{file}:\{line}: "
          None => "make: "
        }
        @stdio.stderr.text.write(
          "\{prefix}warning: undefined variable '\{name}'\n",
        )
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
  if !value.contains("$") {
    return value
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
        let function_name = make_function_name(name)
        if function_name is Some(fn_name) {
          reject_unsupported_function(fn_name)
        }
        if function_name is Some("error" | "warning" | "info" as function) {
          let message = expand(
            @syntax.trim_make_space_start(name[function.length():].to_owned()),
            variables,
            automatic,
            depth + 1,
            cwd~,
            exported~,
            state~,
          )
          let location = match state.location {
            Some((file, line)) if file != "<builtin>" => "\{file}:\{line}"
            _ => "make"
          }
          match function {
            "error" =>
              raise FatalExpansion("\{location}: *** \{message}.  Stop.")
            "warning" => @stdio.stderr.text.write("\{location}: \{message}\n")
            _ => @stdio.stdout.text.write(message + "\n")
          }
        } else if function_name == Some("shell") {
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
        } else if function_name is Some(function) &&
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
    if !(origin is (CommandLine | Override(_, _))) {
      match previous.origin {
        CommandLine | EnvironmentOverride | Override(_, _) => return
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
      Definition(file, line) | Override(file, line) => Some((file, line))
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
