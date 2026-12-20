///|
priv suberror ExpansionFailure {
  ExpansionFailure(String)
  RecursiveDefinition(String, Int32, String)
}

///|
priv struct Recipe {
  text : String
  source : String
  line_number : Int32
}

///|
fn Recipe::is_recursive(self : Recipe) -> Bool {
  self.text.trim_start(chars=" \t@-").has_prefix("+") ||
  self.text.contains("$(MAKE)") ||
  self.text.contains("${MAKE}")
}

///|
priv struct PreparedRecipe {
  origin : Recipe
  command : String
  silent : Bool
  ignore_error : Bool
  recursive : Bool
}

///|
priv struct PreparedRecipes {
  commands : Array[PreparedRecipe]
  automatic : Map[String, String]
  mut environment : Map[String, String]?
}

///|
async fn prepare_recipes(
  rule : Rule,
  database : Database,
  settings : Settings,
  newer_dependencies : Array[String],
) -> PreparedRecipes {
  settings.expansion_lock.acquire()
  defer settings.expansion_lock.release()
  let automatic = automatic_variables(
    rule.target,
    rule.stem,
    rule.dependencies,
    newer_dependencies~,
  )
  let commands : Array[PreparedRecipe] = []
  for recipe in rule.recipes {
    let expanded = expand(
      recipe.text,
      database.variables,
      automatic,
      0,
      cwd=settings.cwd,
      exported=database.exported,
      state=database.expansion(
        location=Some((recipe.source, recipe.line_number)),
      ),
    ) catch {
      MakeError(message) => raise ExpansionFailure(message)
      error => raise error
    }
    let mut silent = settings.silent
    let mut ignore_error = settings.ignore_errors
    let mut recursive = recipe.is_recursive()
    let mut start = 0
    while start < expanded.length() {
      match expanded[start] {
        '@' => silent = true
        '-' => ignore_error = true
        '+' => recursive = true
        ' ' | '\t' => ()
        _ => break
      }
      start += 1
    }
    let command = expanded[start:].to_owned()
    commands.push({ origin: recipe, command, silent, ignore_error, recursive, })
  }
  { commands, automatic, environment: None, }
}

///|
async fn run_recipe(
  recipe : PreparedRecipe,
  prepared : PreparedRecipes,
  database : Database,
  settings : Settings,
) -> Int32 {
  settings.expansion_lock.acquire()
  let mut expanding = true
  defer (if expanding { settings.expansion_lock.release() })
  settings.output.enter()
  if !recipe.silent || settings.dry_run || settings.trace {
    @stdio.stdout.text.write(recipe.command + "\n")
  }
  // GNU avoids constructing a target environment for a pure colon no-op,
  // empty recipes, and dry-run lines that do not actually execute.
  if recipe.command == ":" || (settings.dry_run && !recipe.recursive) {
    return 0
  }
  let environment = match prepared.environment {
    Some(environment) => environment
    None => {
      let environment = command_environment(
        database,
        automatic=prepared.automatic,
      ) catch {
        MakeError(message) => raise ExpansionFailure(message)
        error => raise error
      }
      prepared.environment = Some(environment)
      environment
    }
  }
  expanding = false
  settings.expansion_lock.release()
  execute_shell(
    @shell.Session::new(name="make", env=environment, cwd=settings.cwd),
    recipe.command,
  )
}
